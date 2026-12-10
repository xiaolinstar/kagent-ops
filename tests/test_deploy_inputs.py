import pathlib
import subprocess
import unittest
ROOT = pathlib.Path(__file__).resolve().parents[1]
class DeployInputsTest(unittest.TestCase):
    def test_invalid_sha_rejected_before_git_or_deploy(self):
        for sha in ('main', 'HEAD', 'abc', '-x', 'a'*40+'\nevil', '$(touch marker)', 'a"; echo injected; #'):
            result = subprocess.run(['bash', str(ROOT/'scripts/ci-cloud-deploy.sh'), sha, 'default'], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('40-character', result.stderr)
    def test_invalid_context_rejected(self):
        for context in ('--help', 'default\nevil', 'kind-kagent', 'docker-desktop'):
            result = subprocess.run(['bash', str(ROOT/'scripts/ci-cloud-deploy.sh'), 'a'*40, context], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn('dirty', result.stderr)
if __name__ == '__main__':
    unittest.main()
