from __future__ import annotations

JAVA_PACKAGE = "com.axisvela:praxo-core"
JAVA_RELEASES = "https://github.com/axisvela/praxo-core/releases"


def _version(value: str) -> str:
    value = str(value).strip()
    return value.removeprefix("v") if not value.startswith("<") else value


def jar_version(entry: dict) -> str:
    """Latest built GitHub Release JAR version (distinct from unreleased source_version)."""
    return _version(entry.get("release_jar_version") or entry.get("source_version", ""))


def gradle_kotlin(version: str) -> str:
    return f'implementation("{JAVA_PACKAGE}:{_version(version)}")'


def gradle_groovy(version: str) -> str:
    return f"implementation '{JAVA_PACKAGE}:{_version(version)}'"


def release_tag(version: str) -> str:
    return f"java/v{_version(version)}"


def release_url(version: str) -> str:
    return f"{JAVA_RELEASES}/tag/{release_tag(version)}"


def release_asset_url(version: str, filename: str) -> str:
    return f"{JAVA_RELEASES}/download/{release_tag(version)}/{filename}"


def jar_name(version: str) -> str:
    return f"praxo-core-{_version(version)}.jar"


def release_assets(version: str) -> list[str]:
    version = _version(version)
    return [
        jar_name(version),
        f"praxo-core-{version}-sources.jar",
        f"praxo-core-{version}-javadoc.jar",
        "pom.xml",
        "SHA256.json",
    ]


def registry_rows(entry: dict) -> str:
    if entry.get("name") != "Java":
        return ""
    published = _version(entry.get("published_version", ""))
    built = jar_version(entry)
    if not published or not built:
        return ""
    return (
        f"| Gradle (Kotlin DSL) | `{gradle_kotlin('<version>')}` |\n"
        f"| Gradle (Groovy DSL) | `{gradle_groovy('<version>')}` |\n"
        f"| Release JAR | [GitHub Release `{release_tag(built)}`]({release_url(built)}) |\n"
    )


def llms_lines(entry: dict) -> str:
    if entry.get("name") != "Java":
        return ""
    published = _version(entry.get("published_version", ""))
    built = jar_version(entry)
    if not published or not built:
        return ""
    return (
        f"- install_gradle: `{gradle_kotlin('<version>')}`\n"
        f"- source_release_jar: [{release_tag(built)}]({release_url(built)}) "
        f"(`{jar_name(built)}`)\n"
    )


def mirror_section(entry: dict) -> str:
    if entry.get("name") != "Java":
        return ""
    published = _version(entry.get("published_version", ""))
    built = jar_version(entry)
    if not published or not built:
        return ""
    jar = jar_name(built)
    return "\n".join([
        "## Gradle and release JAR",
        "",
        "Use the Maven Central version with Gradle (Kotlin DSL):",
        "",
        "```kotlin",
        gradle_kotlin(published),
        "```",
        "",
        "Groovy DSL:",
        "",
        "```groovy",
        gradle_groovy(published),
        "```",
        "",
        (f"`{release_tag(built)}` is published on Maven Central; prefer the Maven Central coordinates above. "
         if built == published else
         f"`{release_tag(built)}` is not on Maven Central yet; use Maven Central `{published}` unless you intentionally select the built JAR. ") +
        f"If you intentionally use the built JAR, download `{jar}` from the [{release_tag(built)} GitHub Release]({release_url(built)}) "
        "and verify its SHA-256 against `SHA256.json`. `files(...)` or `flatDir` is a local-JAR path, not Maven Central resolution "
        "and does not run transitive Maven dependencies:",
        "",
        "```kotlin",
        f'implementation(files("libs/{jar}"))',
        "```",
        "",
        "If using `flatDir`, also exclude that group from Maven Central resolution so the cached Maven module cannot silently shadow `libs`, and pin the module name:",
        "",
        "```kotlin",
        "repositories {",
        '    flatDir { dirs("libs") }',
        "    mavenCentral { content { excludeGroup(\"com.axisvela\") } }",
        "}",
        "dependencies {",
        f'    implementation("{JAVA_PACKAGE}:{built}")',
        "}",
        "```",
    ]) + "\n"


def sample_host_gradle(host: dict) -> str:
    published = _version(host.get("published_version", ""))
    if host.get("key") != "java" or not published:
        return ""
    return gradle_kotlin(published)


def sample_host_lines(host: dict) -> list[str]:
    gradle = sample_host_gradle(host)
    if not gradle:
        return []
    published = _version(host.get("published_version", ""))
    source = jar_version(host)
    lines = [
        f"- Host Gradle (Kotlin DSL): `{gradle}`",
        f"- Host Gradle (Groovy DSL): `{gradle_groovy(published)}`",
    ]
    if source and source != published:
        jar = jar_name(source)
        lines.append(
            f"- Host built source release JAR before Maven Central publication: "
            f"[`{jar}`]({release_url(source)}) "
            f"(`implementation(files(\"libs/{jar}\"))`)"
        )
    return lines
