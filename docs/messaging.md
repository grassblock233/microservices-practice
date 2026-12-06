# 订单创建事件与站内通知

`POST /api/orders` 继续同步校验用户、扣减库存并保存订单。订单和明细提交后，`order-service` 才发送 `OrderCreated`；它不等待 `notification-service` 消费。`201 Created` 表示订单已经创建，**不表示已支付，也不表示通知已经生成**。

| 项目 | 值 |
|---|---|
| 领域事件 | `OrderCreated` |
| 生产者 | `order-service` |
| 消费者 | `notification-service`，写入独立的 `campus_notification` |
| Exchange | `order.exchange`，持久化 Direct Exchange |
| Routing Key | `order.created` |
| Queue | `order.notification.queue`，持久化 |
| 死信路径 | `order.dlx` → `failed` → `order.notification.dead` |

完整消息 JSON 示例：

```json
{
  "eventId": "19d65981-893f-4bae-aaeb-093814fbcd2a",
  "type": "OrderCreated",
  "orderNo": "cc70cf18-eda1-4223-8a54-ac9b6bc40f14",
  "userId": "student-1",
  "merchantId": 10,
  "occurredAt": "2026-12-06T04:30:00Z"
}
```

消息不包含配送地址、备注和订单明细。两个服务声明相同的交换机、绑定与队列；通知事务提交后才确认消费，重复投递相同 `eventId` 不会增加通知记录。查询接口为 `GET /api/notifications/orders/{orderNo}`，经网关认证后只返回本人通知，响应形如 `{"eventId":"…","orderNo":"…","message":"订单已创建"}`；尚未消费或不是本人订单均为 `404`。

## 部署和完整流程验证

在现有 `.env` 中补齐 `RABBITMQ_PASSWORD`、`NOTIFICATION_DB_PASSWORD` 和 `NOTIFICATION_MYSQL_ROOT_PASSWORD`，可选 `RABBITMQ_USER`（默认 `campus`）和 `RABBITMQ_MANAGEMENT_PORT`（默认 `15672`）。请勿将 `.env` 提交。RabbitMQ 管理界面仅监听宿主机回环地址；AMQP 和通知数据库不发布宿主机端口。保留 README 中的 Nacos 初始化步骤。

```bash
docker compose config --quiet
docker compose up -d --build
docker compose ps
read -rsp 'student1 密码: ' DEMO_STUDENT_PASSWORD; echo
export DEMO_STUDENT_PASSWORD
bash scripts/test/message-test.sh
unset DEMO_STUDENT_PASSWORD
```

脚本需要 `curl` 和 `jq`，默认访问 `http://localhost:8080`，也可以传入 `GATEWAY_URL` 或 `GATEWAY_PORT`。它只提交一次真实测试订单，再轮询查询同一订单号的通知；**每次成功会新增一笔订单并扣减一份库存**，不会自动清理数据或操作容器。通知超时时请根据脚本打印的订单号排查，不要为同一笔订单直接重试下单。

## 故障边界

- **只停消费者**：可用 `docker compose stop notification-service`，保留 RabbitMQ，手动按正常 API 下单并记录 `201` 返回的订单号。通过 `docker compose exec rabbitmq rabbitmqctl list_queues name messages_ready consumers` 查看通知队列积压；`docker compose start notification-service` 后核对积压减少并查询同一订单号的通知。此实验以事件成功入队为前提。
- **消费失败**：对监听器中的处理异常最多尝试三次（首次加两次重试），最终拒绝且不重新入队，由死信交换机转发。用 `docker compose logs notification-service` 和死信队列定位问题；不会自动重放。
- **发布失败**：直接发送使用 `AFTER_COMMIT`，序列化或发送抛异常时打印 `order_notification_send_failed`、`eventId` 和 `orderNo`，不改变已提交的订单。发送调用本身仍可能占用请求时间。提交与发布不是原子操作，`order_notification_sent` 不是 Broker 确认；没有 Outbox 或自动补发。此方案也不解决远端库存扣减和本地订单保存的跨库一致性。
