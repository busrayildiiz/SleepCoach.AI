import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / '.github/scripts/ios-products.sh'


class ProductTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.builder = self.root / 'builder'
        self.consumer = self.root / 'runner'
        self.products = self.builder / 'DerivedData/Build/Products'
        self.products.mkdir(parents=True)
        (self.products / 'App.xctestrun').write_bytes(b'test plan')
        self.output = self.root / 'env'
        for runner in [self.builder, self.consumer]:
            evidence = runner / 'CIArtifacts'
            evidence.mkdir(parents=True)
            (evidence / 'revision.txt').write_text('abc123')
            (evidence / 'toolchain.log').write_text('Xcode 16.4')

    def transfer(self, command, simulator='compact'):
        if command == 'restore':
            shutil.copytree(self.builder / 'TestProducts', self.consumer / 'TestProducts', dirs_exist_ok=True)
        env = dict(os.environ, RUNNER_TEMP=str(self.builder if command == 'pack' else self.consumer),
                   GITHUB_ENV=str(self.output), SIMULATOR_CLASS=simulator)
        return subprocess.run(['bash', SCRIPT, command], env=env, text=True, capture_output=True, cwd=ROOT)

    def test_separate_runners_keep_app_permissions_links_and_the_same_test_plan(self):
        binary = self.products / 'runner'
        binary.write_bytes(b'app')
        binary.chmod(0o755)
        (self.products / 'link').symlink_to('runner')
        self.transfer('pack').check_returncode()
        self.transfer('restore').check_returncode()
        path = self.consumer / 'DerivedData/Build/Products'
        self.assertEqual(self.output.read_text().strip(), f'XCTESTRUN={path}/App.xctestrun')
        self.assertEqual((path / 'App.xctestrun').read_bytes(), b'test plan')
        self.assertTrue(os.access(path / 'runner', os.X_OK))
        self.assertTrue((path / 'link').is_symlink())

    def test_wrong_device_revision_or_toolchain_cannot_supply_products(self):
        self.transfer('pack').check_returncode()
        self.assertNotEqual(self.transfer('restore', 'standard').returncode, 0)
        for field in ['revision.txt', 'toolchain.log']:
            path = self.consumer / 'CIArtifacts' / field
            original = path.read_text()
            path.write_text('different')
            self.assertNotEqual(self.transfer('restore').returncode, 0)
            path.write_text(original)
        self.assertFalse(self.output.exists())

    def test_missing_or_ambiguous_test_plan_fails(self):
        (self.products / 'Extra.xctestrun').write_bytes(b'other plan')
        self.assertNotEqual(self.transfer('pack').returncode, 0)
        for plan in self.products.glob('*.xctestrun'):
            plan.unlink()
        self.assertNotEqual(self.transfer('pack').returncode, 0)
