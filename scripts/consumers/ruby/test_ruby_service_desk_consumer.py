from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]
FIXTURE = Path(__file__).resolve().parent / "service_desk"


def ruby_command():
    ruby = os.environ.get("PRAXO_RUBY") or shutil.which("ruby")
    if ruby is None:
        raise AssertionError("Ruby is required for the Ruby service-desk consumer test")
    return ruby


class RubyServiceDeskConsumerTests(unittest.TestCase):
    def test_published_gem_reviews_and_denies_without_effects(self):
        build = ROOT / "build"
        build.mkdir(exist_ok=True)
        ruby = ruby_command()
        with tempfile.TemporaryDirectory(prefix="praxo-ruby-desk-", dir=build) as directory:
            app = Path(directory)
            shutil.copy2(FIXTURE / "service_desk.rb", app)
            vendor = app / "vendor"
            environment = {**os.environ, "GEM_HOME": str(vendor), "GEM_PATH": str(vendor)}
            install = subprocess.run(
                [ruby, "-S", "gem", "install", "--install-dir", str(vendor),
                 "--no-document", "praxo-core", "-v", "0.14.0"],
                cwd=app, env=environment, capture_output=True, text=True,
                encoding="utf-8", errors="replace", timeout=300,
            )
            self.assertEqual(install.returncode, 0, install.stdout + install.stderr)
            result = subprocess.run(
                [ruby, "service_desk.rb"], cwd=app, env=environment,
                capture_output=True, text=True, encoding="utf-8",
                errors="replace", timeout=120,
            )
            output = (result.stdout or "") + (result.stderr or "")
            self.assertEqual(result.returncode, 0, output)
            lines = [line.strip() for line in output.splitlines()
                     if line.strip().startswith(("allow:", "deny:"))]
            self.assertEqual(lines[-2:], [
                "allow: draft=review_only; state=approved; effects=0",
                "deny: policy rejected; effects=0",
            ])


if __name__ == "__main__":
    unittest.main()
