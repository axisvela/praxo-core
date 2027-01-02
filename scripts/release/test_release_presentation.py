from pathlib import Path
import ast
import re
import unittest
import xml.etree.ElementTree as ET

import yaml


ROOT = Path(__file__).resolve().parents[2]


class ReleasePresentationTests(unittest.TestCase):
    def test_java_scm_tag_tracks_package_version(self):
        pom = ET.parse(ROOT / 'language/java/pom.xml')
        ns = {'m': 'http://maven.apache.org/POM/4.0.0'}
        version = pom.findtext('m:version', namespaces=ns)
        tag = pom.findtext('m:scm/m:tag', namespaces=ns)
        self.assertEqual(tag, f'java/v{version}')
        self.assertNotIn('${', tag)

    def test_delphi_runner_example_sources_exist(self):
        root = ROOT / 'language/delphi'
        tree = ast.parse((root / 'run-tests.py').read_text(encoding='utf-8'))
        examples = [node.value for node in ast.walk(tree)
                    if isinstance(node, ast.Constant) and isinstance(node.value, str)
                    and node.value.endswith('.pas')]
        self.assertTrue(examples)
        for example in examples:
            with self.subTest(example=example):
                self.assertTrue((root / example).is_file())

    def test_github_release_publishers_set_latest_explicitly(self):
        publishers = []
        for path in (ROOT / '.github/workflows').glob('*.yml'):
            text = path.read_text(encoding='utf-8')
            for line in text.splitlines():
                if 'gh release create ' not in line:
                    continue
                publishers.append(path.name)
                if path.name == 'release.yml':
                    self.assertIn('--latest', line)
                    self.assertNotIn('--latest=false', line)
                else:
                    self.assertIn('--latest=false', line, path.name)
        self.assertIn('release.yml', publishers)
        self.assertIn('release-go.yml', publishers)
        self.assertIn('release-language-source.yml', publishers)

    def test_language_source_release_requires_existing_scoped_tag(self):
        path = ROOT / '.github/workflows/release-language-source.yml'
        config = yaml.safe_load(path.read_text(encoding='utf-8'))
        job = config['jobs']['publish']
        self.assertEqual(job['if'], "github.ref == 'refs/heads/main'")
        validation = next(
            step for step in job['steps']
            if step.get('name') == 'Validate existing language source tag'
        )
        publication = next(
            step for step in job['steps']
            if step.get('name') == 'Publish source notes without changing Core Latest'
        )
        script = validation['run']
        pattern = re.search(r'\[\[ "\$SOURCE_TAG" =~ (.*?) \]\]', script).group(1)
        for tag in ('octave/v0.2.1', 'python/v0.3.0', 'csharp/v1.2.3'):
            self.assertIsNotNone(re.fullmatch(pattern, tag))
        for tag in ('v2.5.2', 'adapters/mcp/v0.1.0', 'python/v0.3.0-rc.1',
                    '--latest', 'python/v1.2.3;echo bad'):
            self.assertIsNone(re.fullmatch(pattern, tag))
        self.assertIn('"$SOURCE_TAG" != spec/*', script)
        self.assertIn('git/ref/tags/$SOURCE_TAG', script)
        self.assertIn('--verify-tag', publication['run'])
        self.assertIn('--latest=false', publication['run'])

    def test_matlab_packaging_does_not_claim_untested_release_range(self):
        source = (ROOT / 'language/matlab/package_toolbox.m').read_text(encoding='utf-8')
        self.assertLess(source.index('run_tests();'), source.index('ToolboxOptions('))
        self.assertIn("testedRelease = ['R' version('-release')];", source)
        self.assertIn('opts.MinimumMatlabRelease = testedRelease;', source)
        self.assertIn('opts.MaximumMatlabRelease = testedRelease;', source)
        self.assertIn('opts.SupportedPlatforms.(platforms{i}) = false;', source)
        self.assertNotIn("'R2020a'", source)
        self.assertNotIn('MatlabOnline = true', source)
        readme = (ROOT / 'language/matlab/README.md').read_text(encoding='utf-8')
        self.assertIn('MATLAB runtime compatibility is unverified', readme[:600])

    def test_public_guidance_separates_claims_and_evidence(self):
        readme = (ROOT / 'README.md').read_text(encoding='utf-8')
        for phrase in ('What Core Implements', 'What Tests Verify',
                       'What the Consumer Must Supply', 'requires Policy unless explicitly opted out',
                       'explicit tool scope', 'legacy defaults are migration-only',
                       'not OS isolation', 'exactly-once', 'Language Release Index'):
            self.assertIn(phrase, readme)
        for prefix in ('', 'zh-CN/'):
            page = (ROOT / 'docs' / prefix / 'languages/registry-pages.md').read_text(encoding='utf-8')
            self.assertRegex(page, r'202[67]-\d{2}-\d{2}')
            self.assertIn('registry-status.md', page)
            self.assertIn('language/registry-metadata.json', page)
            status = (ROOT / 'docs' / prefix / 'languages/registry-status.md').read_text(encoding='utf-8')
            java_row = re.search(r'^\| Java \| .+$', status, re.MULTILINE)
            self.assertIsNotNone(java_row)
            row = java_row.group()
            version_match = re.search(r'\|\s*`(\d+\.\d+\.\d+)`\s*\|', row)
            self.assertIsNotNone(version_match)
            version = version_match.group(1)
            self.assertIn(f'/{version}/', row)
            self.assertIn(f'`java/v{version}`', row)
            self.assertIn('Maven', status)
            self.assertIn('MATLAB', page + status)
            release = (ROOT / 'docs' / prefix / 'project/release/releasing.md').read_text(encoding='utf-8')
            self.assertIn('--latest=false', release)


if __name__ == '__main__':
    unittest.main()
