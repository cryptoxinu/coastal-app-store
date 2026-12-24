import os, pathlib, subprocess, unittest

SCRIPT = pathlib.Path(__file__).with_name('check_publisher.sh')
NAME = 'u/a-rider-name-too-long-to-exist'
LINK = 'https://www.reddit.com/user/a-rider-name-too-long-to-exist'


def check(name, contact, public='NO'):
    env = {'PATH': os.environ['PATH'], 'COASTAL_PUBLISHER': name, 'COASTAL_CONTACT': contact, 'COASTAL_PUBLIC': public}
    return subprocess.run(['sh', SCRIPT], env=env, capture_output=True, text=True)


class PublisherTests(unittest.TestCase):
    def test_a_test_build_may_use_sample_values(self):
        self.assertEqual(check('Personal test build', 'https://example.com/help').returncode, 0)

    def test_a_public_build_takes_a_reddit_link(self):
        for contact in (LINK, 'https://reddit.com/u/a-rider-name-too-long-to-exist/', 'https://www.reddit.com/message/compose/?to=a-rider-name-too-long-to-exist&subject=Coastal'):
            self.assertEqual(check(NAME, contact, 'YES').returncode, 0, contact)

    def test_missing_or_malformed_values_fail_every_build(self):
        for name, contact in [('', LINK), ('  ', LINK), ('Two\nlines', LINK), (NAME, ''), (NAME, 'a-rider-name-too-long-to-exist'), (NAME, LINK + ' '),
                              (NAME, 'http://www.reddit.com/user/a-rider-name-too-long-to-exist'), (NAME, 'https://reddit'), (NAME, 'someone@example.com'),
                              (NAME, 'mailto:someone@example.com'), (NAME, 'https://someone@example.com'), (NAME, LINK + '"')]:
            for public in ('NO', 'YES'):
                self.assertEqual(check(name, contact, public).returncode, 1, (name, contact))

    def test_a_public_build_refuses_sample_values(self):
        for name in ('Personal test build', 'TEST BUILD', 'Your Name', 'TBD', 'Example Inc', 'Coastal', '$(COASTAL_PUBLISHER)'):
            self.assertEqual(check(name, LINK, 'YES').returncode, 1, name)
        for contact in ('https://example.com/help', 'https://www.reddit.com/', 'https://www.reddit.com', 'https://www.reddit.com/user/your_name',
                        'https://www.reddit.com.harbor.club/user/x', 'https://harbor.club/reddit.com/x'):
            self.assertEqual(check(NAME, contact, 'YES').returncode, 1, contact)

    def test_a_mistyped_setting_is_not_read_as_no(self):
        self.assertEqual(check(NAME, LINK, 'true').returncode, 1)

    def test_a_failure_never_prints_a_value(self):
        for name, contact in (('Test build Secretname', LINK), (NAME, 'Secret address'), (NAME, 'https://harbor.club/Secret')):
            result = check(name, contact, 'YES')
            self.assertEqual(result.returncode, 1)
            self.assertIn('error: ', result.stderr)
            self.assertNotIn('Secret', result.stdout + result.stderr)


if __name__ == '__main__':
    unittest.main()
