# 第 12 周：校园外卖订单服务扩容与验证

2026 年 12 月 13 日，实验 `week12-20261213-151908-150046` 通过。A 创建的订单可由 B 读取；停止 A 后，B 创建的另一笔订单也能在缩容只剩 A 时读回。两次写入及全部业务查询均经 `http://localhost:8080`。

## 一、扩容方案

选择 `order-service`。学生通过网关提交订单，订单服务校验用户、扣减菜品库存，并将订单和明细持久化到 `order-db` 中的 MySQL 库 `campus_order`。查询详情时按 `orderNo` 读取历史订单与明细。本实验只增加应用实例，不复制或分片数据库。

```text
学生 → Gateway（默认 localhost:8080）→ lb://order-service
             ↑                          ├─ A:8083 ─┐
       Nacos 提供健康实例列表             └─ B:8083 ─┴→ order-db:3306/campus_order
```

| 阶段 | 运行实例 | 通过同一网关验证的业务 |
| --- | --- | --- |
| 单实例 | 原实例 A | 建立实验订单 O1 并查回 |
| 扩容 | A、B | 重复读取 O1，分别核对两个容器的请求日志 |
| 停止原实例 | B | 读取 O1，再创建并查回 O2 |
| 恢复并缩容 | A、B 恢复后保留一个 | 再次核对 O1 和 O2，不预设 Compose 保留哪个容器 |

业务入口见 [OrderController](../../../services/order-service/src/main/java/com/zjgsu/lht/controller/OrderController.java)：`POST /api/orders` 创建订单，`GET /api/orders/{orderNo}` 查详情。脚本还通过同一网关登录和查询商家 10 的菜单。

网关可能将相邻两次请求交给不同实例。若订单只存在 A 的内存或容器本地，B 就无法稳定读到 O1。两个副本共用订单库，但各自建立连接池。若每个池的上限为 P，订单服务的连接上限合计由 P 增至 2P，实际占用取决于负载和池配置。扩容前还要为其他客户端预留数据库连接。

## 二、多实例配置

| 文件 | 核对内容 |
| --- | --- |
| [compose.yaml](../../../compose.yaml) 的 `order-service` | 无固定 `container_name`，不发布宿主机端口；各容器内部监听 8083，使用 `jdbc:mysql://order-db:3306/campus_order` 和 `nacos:8848` |
| [订单服务配置](../../../services/order-service/src/main/resources/application.yml) | 同名 `order-service`，注册组 `CAMPUS_TAKEAWAY_GROUP`，默认命名空间 `dev`，未写死共同实例地址 |
| [网关路由](../../../services/gateway-service/src/main/resources/application.yml) | `orders` 路由指向 `lb://order-service`，由服务发现提供实例，不绑定容器 IP |
| [OrderService.getOrder](../../../services/order-service/src/main/java/com/zjgsu/lht/service/OrderService.java) | 校验访问权限并读取明细后记录 `event=order_queried orderNo=...`，不记录认证信息或配送地址 |

沿用主 Compose 文件，不使用针对菜品服务的 `compose.scale.yaml`。先在单实例下创建 O1，再执行 `sudo docker compose up -d --no-deps --scale order-service=2 order-service`。原容器 `order-service-1` 保持运行，新容器 `order-service-2` 启动。

![Compose 中订单服务共用的数据库地址、依赖及 Nacos 配置](screenshots/submit/2-1-compose.png)

![上方为订单服务注册与数据源，下方为 Gateway 的 orders 路由](screenshots/submit/2-2-routing.png)

![扩容命令、Compose 启动结果与脚本读到的两个容器 ID](screenshots/submit/2-3-scale.png)

Nacos 在 `dev` 命名空间、`CAMPUS_TAKEAWAY_GROUP` 分组下显示 `order-service` 的 IP 数和健康实例数均为 2。详情页列出的 `172.18.0.13:8083`、`172.18.0.11:8083` 均健康。地址用于核对注册状态；下文以容器 ID 区分请求处理者，不按 IP 列表顺序推断 A、B。

![Nacos 服务列表及订单服务两个健康地址](screenshots/submit/2-4-nacos.png)

## 三、扩容验证

### 准备环境

两个终端都进入项目根目录，使用同一套 Compose 环境。按 [项目说明](../../../README.md) 准备 `.env`，首次使用先启动 `docker compose up -d nacos`，在 `http://localhost:18080/` 完成管理员初始化。确认已启用下单、`student1` 可用，商家 10 至少有一种在售菜品库存不少于 2。准备 Bash、Docker Compose、curl、jq。

以下为复现步骤。终端一执行 Docker 操作，终端二运行一次交互式[验证脚本](../../../scripts/scaling-test.sh)。本次截图使用 `sudo bash scripts/scaling-test.sh`；复现时如需提权，建议仅给 Docker 命令加 `sudo`，终端二用 `DOCKER_SUDO=1 bash scripts/scaling-test.sh`。每次暂停时，先在终端一完成该步，确认就绪后再回到终端二按回车。

### 阶段 1：记录原容器与 O1

终端一重新构建，确保包含查询日志。等待依赖、订单服务和网关就绪。

```bash
docker compose up -d --build --scale order-service=1
docker compose ps
FIRST=$(docker compose ps -q order-service)
printf 'A=%s\n' "$FIRST"
```

若需 sudo，赋值命令为 `FIRST=$(sudo docker compose ps -q order-service)`。终端一保持打开，后续停启使用同一个 `FIRST`，不要在扩容后重新赋值。

终端二执行，按提示输入学生密码，输入不回显。非默认网关可在命令前设置 `GATEWAY_URL=http://localhost:实际端口`。

```bash
bash scripts/scaling-test.sh
```

`sudo docker compose ps -q order-service` 与脚本均只列出原实例 A：`563f7c926d3e0d5a904c9b29afe14c78221909903771c3d38a14487c7068ac73`。创建 O1 后，详情中的订单号与创建响应一致，备注为 `week12-20261213-151908-150046-O1`，金额为 12.50 元。

![单实例启动、原容器 ID 和 O1 创建与读回](screenshots/submit/3-1-baseline.png)

### 阶段 2：验证两实例均处理 O1

```bash
docker compose up -d --no-deps --scale order-service=2 order-service
docker compose ps order-service
```

等 Nacos 显示两个健康实例后继续。A 的 ID 未变，新增 B 的 ID 为 `ffc5eca36a94b6621c19f5df34ef5d4f657b4061737764e5cf91955087e710ff`。

脚本从此时开始计时，重复请求同一笔 O1，并分别读取两个容器在该时间之后的 `docker logs --timestamps`。仅匹配携带 O1 订单号的查询事件，不把第一阶段日志算入。输出前缀为容器 ID 前 12 位，和上一步的完整 ID 对照。无需严格轮流命中。

第一次查询累计命中 1/2 个实例，第二次达到 2/2。以下摘录应用日志中的 UTC 时间、容器短 ID 和事件字段。两条日志相隔约 1.32 秒，均为原订单 O1，不是两笔不同订单。

```text
563f7c926d3e 2026-12-13T07:24:20.502Z event=order_queried orderNo=4131b12f-d1c8-4f01-aeec-a30cdc2e3111
ffc5eca36a94 2026-12-13T07:24:21.826Z event=order_queried orderNo=4131b12f-d1c8-4f01-aeec-a30cdc2e3111
```

![两个容器分别记录了 O1 的查询事件](screenshots/submit/3-2-dual.png)

### 阶段 3：停止 A，仅保留 B

```bash
docker stop "$FIRST"
docker compose ps -a order-service
```

停止的是阶段 1 记录的 A。人工等待发现列表刷新后继续，脚本确认 A 已退出，运行列表仅有 `ffc5eca36a94`。经同一网关查回 O1 后，B 创建并读回 O2。两笔订单金额相同，但订单号、备注不同。该阶段输出未出现 GET 失败重试提示。

![停止原容器后仅 B 运行，读取 O1 并创建、读回 O2](screenshots/submit/3-3-stop.png)

### 阶段 4：先恢复，再缩容

```bash
docker start "$FIRST"
docker compose ps order-service
```

等 Nacos 再次显示两实例健康，回车让脚本核对恢复的两个 ID。**等脚本提示缩容后**，再执行：

```bash
docker compose up -d --no-deps --scale order-service=1 order-service
docker compose ps order-service
```

恢复后脚本列出 A、B 两个原 ID。缩容并等待就绪后，仅保留 `563f7c926d3e`（A）。脚本再次查回两笔订单，未显示 GET 失败重试，最终输出 `PASS week12-20261213-151908-150046：双实例命中、停机后读写、缩容后两笔订单核对通过`。

![恢复 A、缩容后仅 A 运行、两笔订单响应和 PASS](screenshots/submit/3-4-final.png)

| 记录 | orderNo | remark | 用户、商家、菜品、数量、金额 | 仅 B 时核对 | 缩容后核对 |
| --- | --- | --- | --- | --- | --- |
| O1 | `4131b12f-d1c8-4f01-aeec-a30cdc2e3111` | `week12-20261213-151908-150046-O1` | student-1、10、1、1、12.50 元 | 与 A 创建时一致 | 一致 |
| O2 | `e2afae12-34e4-478a-a0be-999ef2b26557` | `week12-20261213-151908-150046-O2` | student-1、10、1、1、12.50 元 | 创建并读回 | 与 B 创建时一致 |

脚本只读取容器状态和日志，不自动改变部署。每次完整运行会实际创建两笔订单并扣减库存，不清库。单次 HTTP 请求最多 10 秒，详情查询遇到网络错误或 5xx 时每隔 2 秒重试，重试窗口为 90 秒；双实例日志核对共用一个 90 秒窗口。人工暂停不计入窗口。关键校验失败返回非零退出码。写入不自动重试，若结果不明先凭实验备注、订单号和日志核对订单及库存。中断后手动恢复单实例再开始新一轮，勿混用两轮截图。截图须隐藏密码、Token 和认证头。

## 四、复盘说明

1. **怎样证明 B 读到了历史数据？** O1 在 B 启动前已由 A 创建。B 的日志有同一订单号，且 A 停止后，B 返回的备注和金额仍一致。反过来，仅 B 运行时创建的 O2 在只剩 A 时也能读到，验证了两个实例共享业务数据。
2. **为什么停止 A 后仍可继续服务？** B 已就绪，网关发现列表更新后仍有转发目标。查详情依赖共享订单库；新建 O2 还需要用户校验、菜品库存和下单开关正常。只验证旧订单查询，不能证明写入链路可用。
3. **扩容的边界是什么？** 增加订单实例不会提高单个订单库的写入上限，也不能替代数据库故障切换。连接池总容量增加还可能加重数据库压力。本实验验证功能和数据共享，不推断吞吐量提升或零中断。
4. **配置与刷新复盘：** 两个容器使用不同 IP 和相同的内部端口 8083，不争用宿主机端口。已核对注册组、共享数据源和 `lb://order-service` 路由。人工等待后各阶段通过，未观察到脚本报错。两次查询的时间差不是网关刷新耗时；本次没有单独测量刷新时间，也不能据此认定切换期间没有短暂失败。
