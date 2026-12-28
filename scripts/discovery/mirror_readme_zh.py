#!/usr/bin/env python3
"""Render Chinese README files for dedicated language mirror repositories."""

from __future__ import annotations

from pathlib import Path

from scripts.discovery.jvm_install import (
    sample_host_gradle as jvm_sample_host_gradle,
    sample_host_lines as jvm_sample_host_lines,
)
from scripts.discovery.mirror_readme import (
    GO_CAPABILITIES,
    ORGANIZATION,
    REPO_PREFIX,
    _capabilities,
    _cell,
    _published,
    _spec_version,
    is_staged_source_tag,
)

ROOT = Path(__file__).resolve().parents[2]
INSTALL_FENCES = {
    "python": "bash", "typescript": "bash", "rust": "bash", "csharp": "bash",
    "powershell": "powershell", "r": "r", "elixir": "elixir", "erlang": "erlang",
    "perl": "bash", "haskell": "bash", "dart": "bash", "octave": "bash", "go": "bash",
    "java": "text", "matlab": "text",
}


def _community_zh() -> str:
    lines = ["## 社区与链接", ""]
    for name, link in (
        ("X", "https://x.com/axisvela"),
        ("微博", "https://weibo.com/u/1936025761"),
        ("LinkedIn", "https://www.linkedin.com/company/axisvela/"),
        ("Facebook", "https://www.facebook.com/profile.php?id=61596905732406"),
        ("YouTube", "https://www.youtube.com/@axisvela"),
        ("Discord", "https://discord.com/channels/1575163993767809064/1575164343148875977"),
        ("GitHub Discussions", "https://github.com/axisvela/praxo-core/discussions"),
        ("GitHub Issues", "https://github.com/axisvela/praxo-core/issues"),
        ("文档", "https://axisvela.github.io/praxo-core/"),
        ("中文文档", "https://axisvela.github.io/praxo-core/zh-CN/"),
        ("Architect", "https://axisvela.architect.pub"),
    ):
        lines.append(f"- {name}: <{link}>")
    return "\n".join(lines)


def mirror_readme_zh(entry: dict, has_examples: bool = False, root: Path = ROOT) -> str:
    key = entry["key"]
    is_go = key == "go"
    name = entry["name"]
    published = _published(entry)
    archive_only = published and "pending" in entry.get("status", "").lower() and (
        "/releases/" in entry.get("url", "")
    )
    registry = entry["registry"]
    if entry.get("url"):
        registry = f"[{registry}]({entry['url']})"
    install_label = "下载" if archive_only else "安装" if published else "构建"
    install_value = (
        f"[Release 资产]({entry['url']})" if archive_only else f"`{entry['install']}`"
        if published else entry.get("source_install", entry["install"])
    )
    docs_zh = f"https://axisvela.github.io/praxo-core/zh-CN/languages/{key}/"
    lines = [
        f"# PRAXO-CORE {name} 框架实现（中文）",
        "",
        "[English README](README.md)",
        "",
        "PRAXO-CORE（praxo-core、praxocore）是一个可嵌入、MIT 许可的 Agent 执行框架，"
        "提供工具调用、Policy、人工审批、checkpoint、事件与流式等能力。"
        f"本仓库是 `{name}` 框架实现的镜像/分发仓库，规范源码位于 "
        f"[axisvela/praxo-core](https://github.com/{ORGANIZATION}/praxo-core)。",
        "",
        "## 概览",
        "",
        "| 项目 | 值 |",
        "| --- | --- |",
        f"| 包名 | `{entry['package']}` |",
        f"| 注册表 | {registry} |",
        f"| {install_label} | {install_value} |",
        f"| 当前源码版本 | `{entry['source_version']}` |",
        f"| 注册表发布 | {'已发布' if published else '未发布'} |",
    ]
    if entry.get("status"):
        lines.append(f"| 发布状态 | {_cell(entry['status'])} |")
    if entry.get("tag"):
        if is_staged_source_tag(entry["tag"], root):
            lines.append(
                f"| 规范源码标签 | `{entry['tag']}`（暂存，尚未创建） |"
            )
        else:
            lines.append(
                f"| 规范源码标签 | [`{entry['tag']}`]"
                f"(https://github.com/{ORGANIZATION}/praxo-core/tree/{entry['tag']}) |"
            )
    if entry.get("tier"):
        lines.append(f"| 层级 | {entry['tier']} |")
    lines.extend([
        f"| 契约 | `SPEC_VERSION` `{_spec_version(root, entry)}` |",
        f"| 文档 | [中文文档]({docs_zh}) / [English]({entry['docs']}) |",
        "| 许可证 | MIT |",
        "",
        "## 快速开始",
        "",
    ])
    if archive_only:
        lines.append(
            f"请从 [已发布 Release 资产]({entry['url']}) 下载。注册表索引仍在等待处理，"
            "不要假定可以通过注册表安装。"
        )
    elif published:
        lines.extend([
            "安装命令：",
            "",
            f"```{INSTALL_FENCES.get(key, 'text')}",
            entry["install"],
            "```",
        ])
    else:
        lines.append(
            "当前没有可用的注册表安装包。请参考[规范源码中的构建说明]"
            f"(https://github.com/{ORGANIZATION}/praxo-core/blob/main/language/{key}/README.md)。"
        )
    lines.extend([
        "",
        "更多安装、构建和验证命令见[中文语言文档](" + docs_zh + ")与英文 "
        f"[`language/{key}/README.md`](https://github.com/{ORGANIZATION}/praxo-core/blob/main/language/{key}/README.md)。",
        "",
        "## 能力范围",
        "",
        "| 能力 | 状态 | 说明 |",
        "| --- | --- | --- |",
    ])
    capabilities = GO_CAPABILITIES if is_go else _capabilities(root, entry)
    if not capabilities:
        capabilities = [("核心 Agent 循环", "native", "请以中文语言文档中的声明范围为准")]
    for capability, status, detail in capabilities:
        lines.append(f"| {_cell(capability)} | {_cell(status)} | {_cell(detail)} |")
    lines.extend([
        "",
        "## 示例与教程",
        "",
    ])
    if is_go:
        lines.extend([
            "- [示例目录](examples)",
            "- [场景教程](Tutorial)",
            "- [参考应用](application)",
        ])
    else:
        lines.extend([
            f"- [示例目录](language/{key}/examples)",
            f"- [场景教程](language/{key}/Tutorial)",
            f"- [参考应用](language/{key}/application)",
        ])
    lines.extend([
        f"- [教程计划（中文）](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/)",
        f"- [100 个候选 Agent 场景（中文）](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/)",
        f"- [教程目录（中文）](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/)",
        "",
        "## 边界与限制",
        "",
        "参考应用源码不等于端到端应用组合验收；请按各 README 声明的范围和证据理解。"
        "PRAXO-CORE 不是托管模型、工作流引擎、身份提供商或安全控制器，"
        "不能据此推断 exactly-once 执行、完整沙箱隔离、生产安全认证、真实 Provider 行为或物理安全。",
        "",
        _community_zh(),
        "",
        "## 仓库布局",
        "",
    ])
    if is_go:
        lines.extend([
            "- `pkg/`、`adapters/`、`cmd/`、`internal/`：Go 模块源码",
            "- `examples/`：可运行示例",
            "- `Tutorial/`：场景教程",
            "- `application/`：参考应用",
            "- `spec/`：共享契约、向量和 parity 清单",
            "- `LICENSE`：MIT 许可证",
        ])
    else:
        lines.extend([
            f"- `language/{key}/`：实现源码、测试、API 快照和示例",
            "- `spec/`：共享契约、向量和 parity 清单",
            "- `LICENSE`：MIT 许可证",
        ])
    lines.extend([
        "",
        "## 规范源码与镜像说明",
        "",
        f"- 规范源码：https://github.com/{ORGANIZATION}/praxo-core"
        + ("" if is_go else f"/tree/main/language/{key}"),
        f"- 镜像仓库：https://github.com/{ORGANIZATION}/{REPO_PREFIX}{key}",
        "- 发布索引：https://axisvela.github.io/praxo-core/languages/registry-status/",
        "",
        (
            "本仓库是规范 Go 源码的 Go 模块发布镜像。monorepo 仍是规范真源；"
            "Go 模块标签和 Release 从本仓库发布，代码由规范 monorepo 的 `language/go` 同步。"
            if is_go
            else f"本仓库是规范 {name} 源码的发现镜像。monorepo 仍是真源和发布工作流来源；"
            "本仓库 `main` 跟踪当前源码而非发布快照，源码标签指向规范 monorepo，"
            "同步分支不会发布镜像标签或注册表包。"
        ),
        "",
        "MIT 许可证。",
        "",
    ])
    return "\n".join(lines)


def sample_mirror_readme_zh(entry: dict, root: Path = ROOT) -> str:
    key = entry["key"]
    host = entry["host"]
    name = entry["name"]
    repo_url = f"https://github.com/{ORGANIZATION}/praxo-core"
    host_docs_zh = f"https://axisvela.github.io/praxo-core/zh-CN/languages/{host['key']}/"
    lines = [
        f"# PRAXO-CORE {name} 示例镜像（中文）",
        "",
        "[English README](README.md)",
        "",
        f"本仓库是 `{name}` 在 [{host['name']} Core]({host['repository_url']}) 之上的教程、"
        "示例和参考应用镜像，不是独立 Core 实现，也没有独立软件包。",
        "",
        "## 概览",
        "",
        "| 项目 | 值 |",
        "| --- | --- |",
        f"| 类型 | {entry['tier']}（仅示例；无独立 Core） |",
        f"| 宿主框架实现 | [{host['name']} Core]({host['repository_url']}) |",
        f"| 宿主包 | `{host['package']}` |",
        f"| 宿主安装/使用 | `{host['install']}` |",
    ]
    if jvm_sample_host_gradle(host):
        lines.append(f"| 宿主 Gradle | `{jvm_sample_host_gradle(host)}` |")
    lines.extend([
        f"| 宿主文档 | [中文]({host_docs_zh}) / [English]({host['docs']}) |",
        f"| 示例源码标签 | [`{entry['tag']}`]({repo_url}/tree/{entry['tag']}) |",
        f"| 当前示例版本 | `{entry['source_version']}` |",
        f"| 契约 | `SPEC_VERSION` `{_spec_version(root, entry)}` |",
        "| 注册表发布 | 未发布（仅示例） |",
        "| 许可证 | MIT |",
        "",
        "## 快速开始",
        "",
        f"请先安装或检出 [{host['name']} Core]({host['repository_url']})：",
        "",
        f"- 宿主包：`{host['package']}`",
        f"- 宿主安装/使用：`{host['install']}`",
        f"- 宿主仓库：{host['repository_url']}",
        f"- 宿主文档：[中文]({host_docs_zh}) / [English]({host['docs']})",
        *jvm_sample_host_lines(host),
        "",
        f"示例说明见 [`{entry['dir']}/README.md`]({entry['dir']}/README.md) 与 "
        f"[`{entry['dir']}/examples/README.md`]({entry['dir']}/examples/README.md)。"
        "示例命令使用 monorepo 路径；在独立示例镜像中请按宿主 Core 的文档调整导入或 classpath。",
        "",
        "## 示例",
        "",
        f"- [示例目录]({entry['dir']}/examples)",
        f"- [宿主 Core 示例](https://github.com/{host['repository']}/tree/main/language/{host['key']}/examples)",
        "- [教程计划（中文）](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/)",
        "- [100 个候选 Agent 场景（中文）](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/)",
        "- [教程目录（中文）](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/)",
        "",
        "## 边界与限制",
        "",
        f"{name} 是 {host['name']} Core 的示例用法，不是独立 Core 实现或独立软件包。"
        "Policy、工具范围、审批和执行控制继承自宿主 Core。"
        "参考应用源码不等于端到端应用验收；PRAXO-CORE 不是托管模型、工作流引擎、"
        "身份提供商或安全控制器，不能据此推断 exactly-once、完整隔离、生产安全认证或物理安全。",
        "",
        _community_zh(),
        "",
        "## 仓库布局",
        "",
        f"- `{entry['dir']}/README.md`：示例概览和宿主边界",
        f"- `{entry['dir']}/examples/`：可运行示例",
        f"- `{entry['dir']}/application/`：参考应用",
        "- `LICENSE`：MIT 许可证",
        "- 宿主 Core 源码仅通过链接引用，不在此仓库内复制",
        "",
        "## 规范源码与镜像说明",
        "",
        f"- 规范源码：{repo_url}/tree/main/{entry['dir']}",
        f"- 宿主框架实现：{host['repository_url']}",
        f"- 镜像仓库：https://github.com/{ORGANIZATION}/{REPO_PREFIX}{key}",
        "- 发布索引：https://axisvela.github.io/praxo-core/languages/registry-status/",
        "",
        f"本仓库是规范 {name} 教程、示例和参考应用的仅示例发现镜像。monorepo 仍是真源；"
        "宿主 Core 源码保留在其独立仓库。本仓库 `main` 跟踪当前源码而非发布快照，"
        "源码标签指向规范 monorepo，同步分支不会发布镜像标签或注册表包。",
        "",
        "MIT 许可证。",
        "",
    ])
    return "\n".join(lines)
