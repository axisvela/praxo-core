# 状态报告架构

PRAXO-CORE（praxo-core、praxocore）分别记录实现、分发和采用。源码测试通过不证明
包已发布，包已发布也不证明独立使用。

## 事实来源

| 事实 | 权威来源 | 不证明什么 |
| --- | --- | --- |
| 源码版本 | 运行时 manifest 与 `VERSION` | 注册表可获取性 |
| 活动源码契约 | `spec/SPEC_VERSION` | 旧版已安装包的契约 |
| 发行版契约绑定 | `spec/implementation-bindings.json` | 发布完成或所有可选能力验收 |
| 已记录注册表版本 | 既有发现目录及生成的 `language/registry-metadata.json` | 在线最新版本、页面渲染或安装成功 |
| 源码标签 / GitHub Release | 分别观察远端标签与 Release | 注册表发布 |
| 消费者或 Provider 验证 | 绑定 revision 的[验证证据](../project/evaluation/verification-evidence.md) | 独立采用或生产就绪 |
| 采用 | 独立复现与持续使用记录 | 普遍市场需求 |

既有发现目录生成注册表元数据，支持状态投影再读取该元数据，生成双语版本对比表。
只比较已记录版本，结果为一致、不同、未记录发布。版本字符串相同不代表消费者验收；
不能从源码版本的契约绑定推断注册表产物的契约。

```text
运行时 manifest -> 既有版本检查
发行版绑定 -> 逐发行版契约检查
发现目录 -> 注册表元数据 -> 双语支持状态投影
绑定 revision 的运行记录 -> 验证与采用声明
```

## 更新状态

取得限定范围的发布证据后才更新既有目录。先生成目录输出，再生成支持状态投影：

```bash
python -m scripts.discovery.sync_language_registry_docs
python -m scripts.discovery.sync_support_status
python -m scripts.discovery.sync_language_registry_docs --check
python -m scripts.discovery.sync_support_status --check
python -m scripts.checks.check_current_status
python -m unittest scripts.validation.test_roadmap scripts.validation.test_current_status -v
```

投影仅管理[支持政策](../languages/support.md)中的版本对比区段。平台限制、产物检查和
历史运行保留在独立证据表及链接记录中。生成过程离线执行，不发现新注册表版本，也不
重跑消费者。缺少区段边界时失败，不静默新增重复表格。文档测试检查漂移，不启动无关
SDK 矩阵。

## 注册表版本存在性

只检查已记录注册表版本是否仍存在，不声称页面已渲染或产物可安装：

```bash
python -m scripts.checks.audit_registry_versions --only Python,Ruby
python -m scripts.checks.audit_registry_versions --check
```

该审计为只读，将 `language/registry-metadata.json` 与公共注册表 API 对比。网络失败记为
`unknown`，不记为缺失；`--check` 在 `unknown` 或 `recorded-missing` 时失败。离线测试注入
注册表响应。它不是安装、页面验收或消费者证据，也不在默认文档门禁中。

Java 观察使用 Maven Central 的 `maven-metadata.xml`，不用独立更新的搜索索引。
`check_registry_state` 检查中英文状态表中的发布版本和源码标签注记。
Java README 安装示例按已发布版本校验，不使用较新的源码版本。

## 验收边界

当前源码默认值写入契约状态与迁移说明，旧行为必须明确标为 Legacy。路线图优先级描述
成果，不推断完成。参考应用只对记录的包、宿主、任务、拒绝和故障路径声明验收。
确定性模式、真实 Provider、独立复现和持续使用仍是独立证据维度。

远端观察应注明日期和限制。GitHub Release 不存在，不代表模块代理无法解析标签。
不能改写历史运行，使其看似验证了更新的契约或包。

注册表发布前，发布元数据区分 `**Status:** prepared` 与 `**Status:** source tagged`。
后者要求双语说明中有匹配的 `**Tag:**` 字段，索引行带 `**source tagged**` 标记。
两种状态都不能替换已发布安装版本或声明注册表发布。这些是结构检查，不是远端标签或
产物验证。
