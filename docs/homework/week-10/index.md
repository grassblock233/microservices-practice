# 第 10 周：配置管理

本周为校园外卖微服务接入 Nacos Config，区分开发与测试/演示配置，并验证运行时配置刷新。敏感凭据继续由本机环境变量提供，不放入 Nacos 配置模板或本仓库。

## 配置中心

**实现思路。** 用户、菜品、订单和网关四个服务均配置 Nacos Config 导入，Compose 启用远程配置。四个服务共享 `DEFAULT_GROUP` 下的 `campus-takeaway.yaml`，集中管理连接池、日志级别、JWT 有效期、Feign 超时和下单开关等非敏感项。远程配置缺失时保留本地默认值；正式验收前应先在 Nacos 发布对应配置。配置项和服务对应关系见[配置指南](../../configuration.md#配置清单)。

**运行命令。** 在仓库根目录准备 `.env`、发布 Nacos 配置并启动服务：

```bash
cp -n .env.example .env
# 按 README.md 的安全配置说明填入本机凭据，并选择 NACOS_NAMESPACE=dev
docker compose config --quiet
docker compose up -d --build --wait
docker compose ps
```

Nacos 控制台地址为 `http://localhost:18080/`。进入 `dev` 命名空间，确认 `campus-takeaway.yaml` / `DEFAULT_GROUP` 已发布；服务注册状态可在控制台查看。当前实现使用统一 Data ID，服务通过 `spring.config.import` 加载配置。

**运行结果。** `dev` 模板包含连接池最大连接数 `5`、最小空闲 `1`、根日志级别 `INFO`、JWT TTL `3600` 秒、Feign 连接/读取超时 `3000/5000 ms` 和下单开关 `true`。Nacos 版本记录及配置内容对比截图见[历史版本](screenshots/屏幕截图_20261129_181218.png)和[配置差异](screenshots/屏幕截图_20261129_181223.png)。这些截图证明控制台中的配置记录，不代表本次重新执行了部署命令。

## 多环境配置

**实现思路。** 提供 `dev`（本地开发、默认验收）和 `test`（测试/演示）两个独立 Namespace。两边使用相同的 Data ID `campus-takeaway.yaml`、配置 Group `DEFAULT_GROUP`，由 `NACOS_NAMESPACE` 选择配置及服务注册命名空间。`dev` 与 `test` 的连接池、日志级别和 JWT TTL 可分别调整；具体属性、值、用途与生效方式见[配置指南](../../configuration.md#配置清单)，模板位于 [`nacos-config/dev/`](../../../nacos-config/dev/campus-takeaway.yaml) 和 [`nacos-config/test/`](../../../nacos-config/test/campus-takeaway.yaml)。

**运行命令。** 首次使用时，在 Nacos 控制台创建 Namespace，显示名称和实际 ID 分别设为 `dev`、`test`；将各自模板以 YAML 格式发布到对应 Namespace，Data ID 填 `campus-takeaway.yaml`、Group 填 `DEFAULT_GROUP`。切换环境前修改仓库根目录 `.env` 中的 `NACOS_NAMESPACE`，然后重建业务服务：

```bash
docker compose up -d --build --wait user-service dish-service order-service gateway-service
```

在控制台目标 Namespace 的服务列表中确认四个服务已注册到 `CAMPUS_TAKEAWAY_GROUP`。环境切换步骤和共享基础设施边界详见[配置指南](../../configuration.md#控制台发布与环境切换)。

**运行结果。** 两套环境模板均已提交，且 Data ID 与配置 Group 一致；`dev` 和 `test` 的参数值按开发与测试/演示用途分别设置。Namespace 隔离配置与服务注册，不隔离数据库、数据卷或账号，因此它们不是互相独立的数据环境。Maven 的 Spring `test` profile 与 Nacos 的 `test` Namespace 是不同概念。

## 动态配置验证

**实现思路。** 订单服务的 `campus.order.creation-enabled` 是运行时开关。订单服务监听配置变化；配置为 `false` 时拒绝新建订单，为 `true` 时恢复原处理流程。脚本 [`scripts/test/config-test.sh`](../../../scripts/test/config-test.sh) 使用同一个“包含不存在菜品”的请求区分开关状态，并核对订单容器身份、订单列表和示例菜品库存未变化，避免成功创建订单或消耗库存。

**运行命令。** 使用 `dev` 环境，在仓库根目录的交互式终端运行：

```bash
bash scripts/test/config-test.sh
```

按脚本提示在 Nacos 控制台 `dev / DEFAULT_GROUP / campus-takeaway.yaml` 中将 `campus.order.creation-enabled` 从 `true` 改为 `false` 并发布；脚本观察到关闭结果后，再改回 `true` 并发布。需要 Docker、curl、Python 3、已初始化的 `student1` 账号，以及可交互的本机 Docker 环境。完整前置条件和中断处理说明见[配置指南](../../configuration.md#交互验收与中断恢复)。

**运行结果。** 2026 年 11 月 29 日的现场验收记录为：基线 `HTTP 404 / DISH_NOT_FOUND`，发布关闭配置后 `HTTP 503 / ORDER_CREATION_DISABLED`，恢复配置后再次得到 `HTTP 404 / DISH_NOT_FOUND`。订单服务未重启，说明配置变更动态生效；同一验收还检查订单列表与示例菜品库存保持不变。脚本会逐阶段打印 PASS/FAIL，退出码为 `0` 表示全部断言通过。截图中的 Nacos 历史版本差异可辅助核对开关从 `false` 恢复到 `true`：[动态变更截图](screenshots/屏幕截图_20261129_181223.png)。此结果是 2026 年 11 月 29 日的现场记录，不应视作当前重新运行结果。

## 安全配置

**实现思路。** 数据库地址与凭据、JWT 签名密钥、Nacos 认证材料及演示账号密码通过本地环境变量注入。仓库只提供 [`.env.example`](../../../.env.example) 配置模板；实际 `.env` 被 `.gitignore` 忽略且未被 Git 跟踪。敏感凭据不写入 Nacos YAML，也不在文档或命令输出中记录。README 已说明复制模板、生成本地密钥及启动服务的方法，详见 [README 环境变量配置](../../../README.md#1-配置环境变量)。

**运行命令。** 在仓库根目录初始化本地环境文件，并按 README 指引填写仅供本机使用的值：

```bash
cp -n .env.example .env
docker compose config --quiet
```

不要把真实凭据粘贴到终端命令、截图或提交内容中。`docker compose config --quiet` 用于检查 Compose 配置能否解析，不会证明凭据有效或服务已成功连接。

**运行结果。** `.env.example` 已提供，README 包含本地环境变量设置说明；Git 忽略规则匹配 `.env`，且 `.env` 不在 Git 索引中。Nacos 中仅保存非敏感业务和运行参数。以上结论由仓库文件与 Git 忽略状态核对，未在本文暴露任何真实密码、令牌或签名密钥。
