# 第 11 周作业：RabbitMQ 异步消息

项目：校园外卖平台。以下运行结果依据 2026 年 12 月 6 日仓库内的验收截图；所有命令从仓库根目录执行。

## 设计领域事件

**实现思路。** 选择“订单创建后生成学生站内通知”。校验用户、扣库存、保存订单和明细仍在同步下单路径中；通知不决定下单成败，可以稍后生成。`order-service` 在 `OrderWriter.save()` 的本地事务内产生 `OrderCreated`，事务提交后才发送；`notification-service` 消费后写入独立的 `campus_notification` 数据库。事件携带唯一 `eventId` 供消费端去重，不包含配送地址、备注或订单明细。

| 项目 | 配置 |
| --- | --- |
| 领域事件 | `OrderCreated` |
| 生产者 | `order-service` |
| 消费者 | `notification-service` |
| Exchange | `order.exchange`（持久化 Direct Exchange） |
| Routing Key | `order.created` |
| Queue | `order.notification.queue` |

完整 JSON 示例见 [消息设计文档](../../messaging.md#订单创建事件与站内通知)。查看事件定义并验证发布事务边界：

```bash
cat services/order-service/src/main/java/com/zjgsu/lht/messaging/OrderCreated.java
mvn -f services/order-service/pom.xml -Dtest=OrderMessagingTest test
```

**结果。** `OrderMessagingTest` 的 3 项测试通过：仅在提交后发送、回滚不发送、发送异常不撤销已提交订单。现场下单返回 `201 Created`，订单仍为 `PENDING_PAYMENT`。因此 `OrderCreated` 表示订单已创建，不代表已支付或通知已生成。见[事件定义截图](screenshots/屏幕截图_20261206_172229.png)和[下单响应截图](screenshots/屏幕截图_20261206_171551.png)。

## 集成 RabbitMQ

**实现思路。** 根目录 [compose.yaml](../../../compose.yaml) 编排 `rabbitmq:4.3.6-management`、通知服务和通知数据库。订单服务和通知服务通过 `RABBITMQ_HOST`、`RABBITMQ_USER` 和 `RABBITMQ_PASSWORD` 连接同一个 Broker，但不直接调用对方。

### 代码中的收发流程

1. **事务内产生事件。** [OrderWriter.save()](../../../services/order-service/src/main/java/com/zjgsu/lht/service/OrderWriter.java) 保存订单和明细后，调用 `ApplicationEventPublisher.publishEvent(...)` 发布 `OrderCreated`。这一步只在订单服务进程内传递事件，**还没有发给 RabbitMQ**。如果本地事务回滚，提交后回调不会执行。
2. **提交后发送 JSON。** [OrderPublisher.publish()](../../../services/order-service/src/main/java/com/zjgsu/lht/messaging/OrderPublisher.java#L22) 使用 `@TransactionalEventListener(phase = AFTER_COMMIT)`，把事件序列化为 JSON，再调用 `RabbitTemplate.convertAndSend("order.exchange", "order.created", payload)`。这三个参数分别是交换机、路由键和消息体。发送调用仍在提交后的回调里执行；下单请求不等的是**消费者处理结果**，而不是发送动作本身。
3. **Broker 路由并暂存消息。** [生产端](../../../services/order-service/src/main/java/com/zjgsu/lht/messaging/OrderMessaging.java)和[消费端](../../../services/notification-service/src/main/java/com/zjgsu/lht/notification/messaging/OrderMessaging.java)的 `OrderMessaging` 声明同一套拓扑。`order.exchange` 是 Direct Exchange，发布时的路由键 `order.created` 与绑定键精确匹配后，消息进入持久队列 `order.notification.queue`。消费者暂停时，只要消息已成功入队，就能等待服务恢复后处理。
4. **监听队列、校验事件、写入通知。** [NotificationListener.receive()](../../../services/notification-service/src/main/java/com/zjgsu/lht/notification/messaging/NotificationListener.java#L26) 通过 `@RabbitListener` 接收队列中的 JSON，解析并校验事件类型、事件 ID、订单号、用户 ID、商家 ID 和时间。接着，[NotificationService.recordOrderCreated()](../../../services/notification-service/src/main/java/com/zjgsu/lht/notification/service/NotificationService.java#L25) 调用 [NotificationWriter.insert()](../../../services/notification-service/src/main/java/com/zjgsu/lht/notification/service/NotificationWriter.java#L16)，在通知库事务中写入“订单已创建”。`eventId` 是通知表主键；写入失败后，只有查到该 `eventId` 已存在才按重复处理，否则将异常抛回监听容器。
5. **确认成功，或重试后转死信。** 监听方法在成功落库或识别到重复事件后正常返回，分别记录 `order_notification_created` 或 `order_notification_duplicate`，由监听容器发送 ACK。[消费端配置](../../../services/notification-service/src/main/resources/application.yml#L25) 使用 `acknowledge-mode: auto` 和 `max-retries: 2`：首次处理失败后最多重试两次，最终拒绝且不重新入队。RabbitMQ 再经 `order.dlx`、路由键 `failed` 将消息转入 `order.notification.dead`。

**发布失败与消费失败不同。** `OrderPublisher` 捕获序列化或发送异常后，记录 `order_notification_send_failed`、`eventId` 和 `orderNo`，不撤销已经提交的订单。`order_notification_sent` 只表示发送调用正常返回，不是 Broker 的入队确认。当前未实现自动补发；未入队的事件也不会出现在死信队列中。

按 [部署说明](../../messaging.md#部署和完整流程验证)补齐 `.env` 并初始化 Nacos 后，可按以下命令部署和检查：

```bash
docker compose config --quiet
docker compose up -d --build
docker compose ps
docker compose exec rabbitmq rabbitmqctl list_queues name messages_ready messages_unacknowledged consumers
docker compose logs --since=1m order-service notification-service
```

**结果。** 管理界面显示 RabbitMQ 4.3.6，业务队列和死信队列均已建立；服务日志记录到同一事件的发出和通知创建。截图证实正常收发，不把死信队列存在当作已执行故障投递实验。实现截图：[连接配置](screenshots/屏幕截图_20261206_172156.png)、[提交后发布](screenshots/屏幕截图_20261206_172529.png)、[消费者监听](screenshots/屏幕截图_20261206_172606.png)、[路由和死信配置](screenshots/屏幕截图_20261206_172722.png)。

## 可观察证据

**实现思路。** 用 RabbitMQ 队列观察消息流量，用 `eventId` 和 `orderNo` 关联生产、消费日志，再用同一个订单号核对通知查询结果。单看业务队列为空不能证明某条消息已消费，需要结合日志和业务结果。

```bash
docker compose exec rabbitmq rabbitmqctl list_queues name messages_ready messages_unacknowledged consumers
docker compose logs --since=1m order-service notification-service |
  grep -E 'order_notification_sent|order_notification_created'
```

管理界面默认访问 `http://localhost:15672` 的 **Queues and Streams**。业务侧用学生身份发起 `POST /api/orders`，取响应中的 `orderNo`，再以同一身份查询 `GET /api/notifications/orders/{orderNo}`；也可以用下节脚本完成这两步。

| 证据 | 观察结果 |
| --- | --- |
| [队列列表](screenshots/屏幕截图_20261206_170253.png) / [业务队列详情](screenshots/屏幕截图_20261206_171734.png) | 可见业务队列和死信队列；详情显示 1 个消费者、有 ACK 活动，截图时 `Ready` 和 `Unacked` 均为 0。 |
| [发送与消费日志](screenshots/屏幕截图_20261206_171534.png) | `order_notification_sent` 与 `order_notification_created` 的 `eventId` 和 `orderNo` 一致；订单号也与[下单 201 响应](screenshots/屏幕截图_20261206_171551.png)一致。 |
| [端到端脚本记录](screenshots/屏幕截图_20261206_173050.png) | 另一次运行中，脚本先输出“订单已创建”，随后输出“已查到订单通知”；两行订单号相同。 |

## 测试

**实现思路。** 订单侧用 H2 和 mock `RabbitTemplate` 验证发送时机及失败隔离；通知侧用 H2 验证重复消息只落一条、通知仅本人可查、非法事件不落库。端到端脚本则在已部署环境中登录 `student1`，选一份有库存的在售菜，只下单一次，并限时轮询该订单的通知接口。成功会创建一笔测试订单并扣减一份库存。

```bash
mvn -f services/order-service/pom.xml test
mvn -f services/notification-service/pom.xml test
bash -n scripts/test/message-test.sh

# 服务已启动后执行；脚本需要 curl 和 jq
read -rsp 'student1 密码: ' DEMO_STUDENT_PASSWORD; echo
export DEMO_STUDENT_PASSWORD
bash scripts/test/message-test.sh
unset DEMO_STUDENT_PASSWORD
```

**结果。** [订单服务测试](screenshots/屏幕截图_20261206_172946.png)通过 35 项，[通知服务测试](screenshots/屏幕截图_20261206_172927.png)通过 3 项，均为零失败、零错误。[端到端运行截图](screenshots/屏幕截图_20261206_173050.png)显示真实下单和通知查询均为 `PASS`，可用同一订单号关联两端日志。