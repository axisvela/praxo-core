# Java 独立消费者

在自己的应用中使用 Maven Central 已发布的 `com.axisvela:praxo-core:0.29.0`，
要求 Java 21 或更新版本；Starter 命令需要 Maven 3.9 或更新版本，或使用带 Java 21
工具链的 Gradle。无需检出 PRAXO-CORE 源码、API Key、模型服务或 AxisVela 产品。
安装需要 Maven Central 访问或已有本地仓库缓存。

## 选择边界

适用于需要显式工具范围与 Policy 的嵌入式模型/工具循环。应用仍负责模型访问、真实身份、
持久审批、外部效果和隔离。它不是托管 Agent 平台、持久图引擎或沙箱服务。
选型前阅读[何时不应选择 Core](when-not-to-use.md)。

## 创建应用

在 `pom.xml` 中声明精确依赖：

```xml
<dependency>
  <groupId>com.axisvela</groupId>
  <artifactId>praxo-core</artifactId>
  <version>0.29.0</version>
</dependency>
```

Gradle 使用相同的 Maven Central 坐标。Kotlin DSL：

```kotlin
implementation("com.axisvela:praxo-core:0.29.0")
```

Groovy DSL：

```groovy
implementation 'com.axisvela:praxo-core:0.29.0'
```

对于此 Maven Central `0.29.0` 验收路径，不要使用 `system` scope、本地 JAR 路径或框架
源码替代构建。测试会验证 Framework 版本，并确认 `Version` 来自已发布的
`praxo-core-0.29.0.jar`。

## 可选：直接使用 GitHub Release JAR（Maven Central 已发布 `0.29.0`）

`0.29.0` 已发布到 Maven Central，日常接入优先使用上面的坐标，不需要下载本地 JAR。
如果需要离线/内网固定 JAR 路径，可使用对应
[GitHub Release](https://github.com/axisvela/praxo-core/releases/tag/java/v0.29.0)
发布已封存的
[`praxo-core-0.29.0.jar`](https://github.com/axisvela/praxo-core/releases/download/java/v0.29.0/praxo-core-0.29.0.jar)、
源码与 Javadoc JAR、`pom.xml` 和
[`SHA256.json`](https://github.com/axisvela/praxo-core/releases/download/java/v0.29.0/SHA256.json)。
请对照 `SHA256.json` 校验 JAR 的 SHA-256，然后直接加入 Gradle：

```kotlin
dependencies {
    implementation(files("libs/praxo-core-0.29.0.jar"))
}
```

`files(...)` 只加载这一个本地 JAR，不会解析 Maven 传递依赖；若使用 `flatDir`，
须排除 Maven Central 上的 `com.axisvela` 组，避免本地缓存的 Maven 模块悄悄覆盖本地 JAR：

```kotlin
repositories {
    flatDir { dirs("libs") }
    mavenCentral { content { excludeGroup("com.axisvela") } }
}

dependencies {
    implementation("com.axisvela:praxo-core:0.29.0")
}
```

JVM 示例 Kotlin、Clojure、Groovy 与 Scala 默认使用 Maven Central 的 Java Core
坐标，不单独发布包；上面的 `files(...)`/`flatDir` 仅为显式本地 JAR 备选。

## 应用源码

以下为 `src/main/java/starter/App.java`，直接渲染自
[受测源码](https://github.com/axisvela/praxo-core/blob/main/language/java/examples/consumer/src/main/java/starter/App.java)。

<!-- java-consumer-source: App.java -->

## 验收测试

以下为 `src/test/java/starter/AppTest.java`，直接渲染自
[受测源码](https://github.com/axisvela/praxo-core/blob/main/language/java/examples/consumer/src/test/java/starter/AppTest.java)。

<!-- java-consumer-source: AppTest.java -->

## 验证

```sh
mvn -B test
mvn -q -B exec:java
```

程序预期输出：

```text
allow: recorded; effects=1
deny: policy rejected; effects=0
```

模型是确定性 fixture，不是真实 LLM。`allowedTools` 限制工具名，Policy 额外检查目标参数。
被拒绝的调用抛出 `PraxoException`，错误码为 `AGENT_POLICY_DENIED`，不得增加内存效果计数。
Starter 使用具名 `allowedTools` 兼容写法。需要合法的纯模型、零工具运行时，应显式使用
`ToolScope.none()`；省略范围不等于空范围。替换为真实模型适配器后仍需保留这些测试。

## 治理验收

`GovernedAcceptanceTest` 增加五项负向检查：

```sh
mvn -B -Dtest=GovernedAcceptanceTest test
```

| 检查 | 必须结果 |
| --- | --- |
| 缺少必需 Policy | 应用守卫在运行前拒绝；工具零副作用 |
| 工具范围为空 | 应用守卫拒绝；工具零副作用 |
| Middleware 改变最终参数 | 最终操作重新授权；拒绝阻止副作用 |
| 审批编辑改变参数 | 编辑后的操作重新授权；拒绝阻止副作用 |
| Policy 服务错误 | 运行 fail closed；工具零副作用 |

使用[受测源码](https://github.com/axisvela/praxo-core/blob/main/language/java/examples/consumer/src/test/java/starter/GovernedAcceptanceTest.java)。
Fixture 守卫属于应用层，并主动拒绝空列表；它不等同于 Core 的显式 None 范围。
已发布 `0.29.0` 要求 Policy 与范围，除非选择文档中的 legacy 或独立 Policy 退出路径。
这些检查不证明真实身份、持久审批、
效果对账或通用安全 Profile。

这些检查仅证明指定发布产物与 fixture 行为，不证明真实模型质量、身份真实性、隔离、持久效果
或生产安全。后续参考[Java 实现指南](../languages/java/index.md)及[安全模型](../security/index.md)。
