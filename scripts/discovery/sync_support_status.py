import argparse
import json
import re
from pathlib import Path

from .sync_language_registry_docs import published_available


ROOT = Path(__file__).resolve().parents[2]


def replace_freshness(text: str, metadata: dict, chinese: bool = False) -> str:
    heading = "### 注册表相对代码的新旧状态" if chinese else "### Registry freshness against code"
    end = "\n不要从注册表安装" if chinese else "\nDo not install a source-tag-only language"
    heading_pattern = re.compile(re.escape(heading) + (r"(?: \{#_6\})?" if chinese else "") + r"\n")
    matches = heading_pattern.findall(text)
    if len(matches) != 1 or text.count(end) != 1:
        raise ValueError("support freshness requires unique section boundaries")
    match = heading_pattern.search(text)
    start = match.end() - 1
    stop = text.index(end)
    if stop <= start:
        raise ValueError("support freshness section boundaries are out of order")
    if chinese:
        lines = [
            "版本对比由 `language/registry-metadata.json` 生成，不是在线 latest 审计。",
            "源码版本由既有 manifest 检查核对；已记录分发版本相同不证明安装、契约或采用验收。",
            "平台限制与消费者证据见上表；更新方式见[状态报告架构](../contributing/status-reporting.md)。",
            "",
            "| 语言 | 代码/manifest 版本 | 已记录分发版本 | 版本对比 |",
        ]
    else:
        lines = [
            "Generated from `language/registry-metadata.json`, not a live latest-version audit.",
            "Existing manifest checks validate source versions; equal recorded distribution versions",
            "do not establish installation, contract or adoption acceptance. Platform limits and",
            "consumer evidence remain in the table above. See [Status Reporting](../contributing/status-reporting.md).",
            "",
            "| Language | Code/manifest version | Recorded distribution version | Version comparison |",
        ]
    lines.append("| --- | --- | --- | --- |")
    for name, entry in sorted(metadata.items()):
        if not entry["tier"].startswith("Core"):
            continue
        source = entry["source_version"].removeprefix("v")
        if published_available(entry):
            version = entry["published_version"].removeprefix("v")
            published = f"[{entry['registry']} `{entry['published_version']}`]({entry['url']})"
            if chinese:
                status = "记录版本一致" if source == version else "记录版本不同"
            else:
                status = "recorded versions equal" if source == version else "recorded versions differ"
        else:
            published = "未记录发布" if chinese else "no recorded publication"
            status = "不推断可获取性" if chinese else "availability not inferred"
        label = "Octave" if name == "GNU Octave" else name
        lines.append(f"| {label} | `{source}` | {published} | {status} |")
    return text[:start] + "\n\n" + "\n".join(lines) + "\n" + text[stop:]


def main(argv: list[str] | None = None, root: Path = ROOT) -> int:
    parser = argparse.ArgumentParser(description="Generate bilingual recorded-version comparisons")
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args(argv)
    metadata = json.loads((root / "language/registry-metadata.json").read_text(encoding="utf-8"))
    files = {}
    for prefix in ("", "zh-CN/"):
        path = root / "docs" / prefix / "languages/support.md"
        text = path.read_text(encoding="utf-8")
        expected = replace_freshness(text, metadata, chinese=bool(prefix))
        if expected != text:
            files[path] = expected
    for path, expected in files.items():
        if args.check:
            print(f"{path.relative_to(root)}: stale support status; run python -m scripts.discovery.sync_support_status")
        else:
            path.write_text(expected, encoding="utf-8")
    return 1 if args.check and files else 0


if __name__ == "__main__":
    raise SystemExit(main())
