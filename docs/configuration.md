# Nacos 配置与手动发布

| Namespace 显示名称 | 实际 ID | 用途 | 配置 Group | 服务注册 Group |
|---|---|---|---|---|
| `dev` | `dev` | 本地开发、手动验收（Compose 默认） | `DEFAULT_GROUP` | `CAMPUS_TAKEAWAY_GROUP` |
| `test` | `test` | 独立发布测试或演示配置 | `DEFAULT_GROUP` | `CAMPUS_TAKEAWAY_GROUP` |

四个服务直接在 `application.yml` 中声明 Nacos 配置导入。远程配置默认关闭，Compose 通过 `SPRING_CLOUD_NACOS_CONFIG_ENABLED=true` 启用，不再使用 Spring `nacos` profile。配置读取和服务注册都使用 `NACOS_NAMESPACE`。导入使用 `optional:nacos:`；远程配置缺失时可使用本地默认值，但部署验收前仍需发布所选命名空间的配置。Nacos 的 `test` 命名空间与 Maven 测试使用的 Spring `test` profile 不同；Maven 测试不需要运行 Nacos 或 MySQL。

## 配置清单

每个命名空间只发布一份 YAML：`nacos-config/<namespace>/campus-takeaway.yaml`。四个服务都导入 `campus-takeaway.yaml`（Data ID），配置 Group 为 `DEFAULT_GROUP`。表中列出各属性的实际使用方和初始值。

| 配置项 | 使用服务 | `dev` | `test` | 生效方式 |
|---|---|---|---|---|
| `spring.datasource.hikari` | `user-service`、`dish-service`、`order-service` | 最大连接数 `5`、最小空闲 `1` | 最大 `10`、最小空闲 `2` | 按启动配置管理 |
| `logging.level.root` | 四个服务 | `INFO` | `WARN` | 按启动配置管理 |
| `campus.auth.jwt-ttl-seconds` | `user-service` | `3600` | `1800` | 启动读取，仅影响之后签发的令牌；网关仍验证令牌自带的 `exp` |
| `spring.cloud.openfeign.client.config.default` | `order-service` | 连接超时 `3000 ms`、读取超时 `5000 ms` | 同 `dev` | 按启动配置管理；Nacos 值优先于应用本地默认值；不自动重试 |
| `campus.order.creation-enabled` | `order-service` | `true` | `true` | 运行时刷新；本地默认 `true` |

只有订单服务监听这个 Data ID 的变更。Nacos 按整个 Data ID 通知刷新，不按 YAML 字段通知；修改共享文件中的其他值也可能触发订单服务重新读取配置。热刷新验收只修改下单开关，其他配置项不要依赖热更新，按启动配置管理。

独立的认证脚本 `scripts/test/auth-test.sh` 固定断言 JWT 有效期为 `3600` 秒，适用于使用 `dev` 模板默认 TTL 的部署。使用 `test` 模板的默认 TTL `1800` 秒时，该脚本会因有效期断言失败；这不表示 JWT 签发异常。

数据库连接地址、账号密码、JWT 签名密钥、Nacos 认证材料和演示账号密码仍由本地注入。不要把这些值放入 Nacos 模板，也不要提交实际的 `.env`。

## 控制台发布与环境切换

1. 按 [README](../README.md) 准备 `.env`、启动 Nacos，在 `http://localhost:18080/` 初始化并登录控制台。
2. 在命名空间列表创建 `dev` 和 `test`，显示名称与实际 ID 均显式填写，不使用生成的 ID。若控制台已存在 `prod`，无需删除；它不属于本项目的 `dev` / `test` 配置流程。
3. 在两个命名空间下分别新建 Data ID `campus-takeaway.yaml`。Group 填 `DEFAULT_GROUP`，格式选 YAML，粘贴对应模板并发布。首次发布、后续编辑和恢复均在控制台手动完成。已有部署先发布新 Data ID，再重新构建业务镜像；至少等旧容器停止使用旧配置后，再决定是否清理旧 Data ID。
4. 在 `.env` 中选择 `NACOS_NAMESPACE=dev` 或 `NACOS_NAMESPACE=test` 后启动业务服务。使用已经包含新导入配置的镜像时，切换环境只需按 README 的命令重建四个业务容器，并在控制台的目标命名空间下确认四个服务已注册至 `CAMPUS_TAKEAWAY_GROUP`。修改启动配置后重启受影响的服务；验收热刷新时只改 `dev` 中的 `campus.order.creation-enabled`，不要重启。

命名空间隔离的是配置与服务注册，不隔离订单、库存或账号。`dev` 和 `test` 共用现有 Nacos、MySQL、数据卷和部署主机；不要为了切换环境而删除数据卷。

## 交互验收与中断恢复

在仓库根目录的本机交互式终端中，运行 `dev` 且只有一个健康的订单实例时，执行 `bash scripts/test/config-test.sh`。脚本需要 Docker、curl、Python 3 和已初始化的 `student1` 账号；密码在终端隐藏输入。Docker 必须使用本机 Unix socket，运行者必须有访问权限，且 Compose 项目名须为 `campus-takeaway`（默认值）。如网关使用非默认本机端口，显式传入 `GATEWAY_PORT`，例如 `GATEWAY_PORT=8088 bash scripts/test/config-test.sh`；如需提权，则使用 `sudo GATEWAY_PORT=8088 bash scripts/test/config-test.sh`。

脚本不读取 `.env`、不调用 Nacos 管理 API，也不要求 Nacos 管理凭据。验收期间请勿重启服务、切换环境或并行执行会改变演示学生订单或示例菜品（商家 `10`、菜品 `1`）库存的操作。

1. 确认 `dev / DEFAULT_GROUP / campus-takeaway.yaml` 中的 `campus.order.creation-enabled` 为 `true`。脚本记录订单容器 ID、启动时间、订单列表和示例库存；同一份合法的缺失菜品请求应返回 `404 / DISH_NOT_FOUND`。
2. 脚本提示后，在控制台把开关改成 `false` 并发布，按 Enter。脚本最多等待 60 秒观察 `503 / ORDER_CREATION_DISABLED`。订单查询仍可用。
3. 脚本提示后，在同一配置中改回 `true` 并发布，按 Enter。脚本最多等待 60 秒观察 `404 / DISH_NOT_FOUND` 恢复。关闭阶段即使验证失败，也要执行恢复；最终仍返回失败。

三个阶段均符合预期，且容器 ID、启动时间、订单列表和库存均不变才算通过。若按 Ctrl+C、中断终端或恢复未通过，在控制台进入 **`dev / DEFAULT_GROUP / campus-takeaway.yaml`**，确认 `campus.order.creation-enabled: true` 并手动发布，再从基线重跑。不要把脚本退出当成恢复完成。

切换到 `test` 后，可在同样的本机交互终端运行脚本，确认它在请求密码或提示修改配置前以非零状态退出；此拒绝检查不需要修改 `test` 开关。可以用 `git check-ignore .env` 和 `git ls-files -- .env` 检查 `.env`（前者应输出 `.env`，后者应无输出）。本验收只验证下单开关，不逐项验证连接池、日志、JWT TTL 或 Feign 超时。
