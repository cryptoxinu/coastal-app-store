import contextlib, html.parser, io, os, pathlib, re, sys, tempfile, unittest
from unittest import mock

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import build

PAGES = ['', 'support', 'terms', 'safety', 'privacy', 'health-data', 'notices']
APPLE = 'https://apps.apple.com/us/app/coastal/id0000000000'
PLAY = 'https://play.google.com/store/apps/details?id=org.example.coastal'


class Reader(html.parser.HTMLParser):
    def __init__(self, text):
        super().__init__()
        self.tags, self.open, self.words, self.links, self.ids = [], [], [], [], []
        self.feed(text)

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        self.tags.append((tag, attrs))
        if tag not in ('meta', 'link', 'path'):
            self.open.append(tag)
        if 'id' in attrs:
            self.ids.append(attrs['id'])
        if tag == 'a':
            self.links.append(attrs['href'])

    def handle_endtag(self, tag):
        if tag != 'path':
            assert self.open.pop() == tag, tag

    def handle_data(self, data):
        if not {'style', 'title'} & set(self.open):
            self.words.append(data)

    @property
    def text(self):
        return ' '.join(' '.join(self.words).split())


def site(**settings):
    clean = {key: value for key, value in os.environ.items() if not key.startswith('COASTAL_')}
    with mock.patch.dict(os.environ, {**clean, **settings}, clear=True):
        return dict(build.pages())


class SiteTests(unittest.TestCase):
    def test_every_page_is_complete_and_loads_nothing_from_elsewhere(self):
        pages, titles, abouts = site(), set(), set()
        self.assertEqual(sorted(pages), sorted(PAGES))
        for path, text in pages.items():
            read = Reader(text)
            self.assertEqual(read.open, [], path)
            self.assertNotRegex(text, r'{{|}}|>None<|="None|\$\(')
            self.assertEqual([tag for tag, _ in read.tags].count('h1'), 1, path)
            self.assertEqual(len(read.ids), len(set(read.ids)), path)
            titles.add(re.search('<title>(.+)</title>', text)[1])
            abouts.add(next(a['content'] for tag, a in read.tags if a.get('name') == 'description'))
            for tag, attrs in read.tags:
                self.assertNotIn(tag, ('script', 'img', 'iframe', 'form'), path)
                self.assertFalse([name for name in attrs if name.startswith('on') or name == 'src'], path)
                if tag == 'link':
                    self.assertTrue(attrs['href'].startswith('data:'), path)
            self.assertNotIn('url(', text)
        self.assertEqual((len(titles), len(abouts)), (len(PAGES), len(PAGES)))

    def test_every_link_leads_somewhere(self):
        pages = site(COASTAL_APP_STORE_URL=APPLE, COASTAL_ANDROID_URL=PLAY)
        for path, text in pages.items():
            read = Reader(text)
            for link in read.links:
                if link.startswith('https://'):
                    continue
                target, _, part = link.partition('#')
                here = os.path.normpath(os.path.join(path or '.', target))
                here = '' if here == '.' else here
                self.assertIn(here, pages, f'{path}: {link}')
                if part and part != 'main':
                    self.assertIn(part, Reader(pages[here]).ids, link)

    def test_the_documents_are_whole(self):
        pages = site()
        for doc, text in build.documents():
            plain = ' '.join(line.strip().lstrip('#- ') for line in text.replace('**', '').splitlines() if line.strip())
            # The date line comes after the title, and links and bold add no words. Compare without spaces.
            shown = re.sub(r'Effective .+? · version \S+', '', Reader(pages[doc['id']]).text, count=1)
            self.assertIn(''.join(plain.split()), ''.join(shown.split()), doc['id'])
            self.assertIn(f"version {doc['version']}", pages[doc['id']])

    def test_a_changed_document_without_its_hash_stops_the_build(self):
        with tempfile.TemporaryDirectory() as tmp:
            copy = pathlib.Path(tmp)
            for file in build.LEGAL.iterdir():
                (copy / file.name).write_bytes(file.read_bytes())
            (copy / 'terms.md').write_text('# Terms of Use\n\nOther words.\n')
            with mock.patch.object(build, 'LEGAL', copy), self.assertRaises(ValueError):
                list(build.pages())

    def test_store_buttons_need_a_setting(self):
        home = Reader(site()[''])
        self.assertIn('Coming soon', home.text)
        self.assertNotIn('App Store', home.text)
        home = Reader(site(COASTAL_APP_STORE_URL=APPLE, COASTAL_ANDROID_URL=PLAY)[''])
        self.assertNotIn('Coming soon', home.text)
        self.assertTrue({APPLE, PLAY} <= set(home.links))

    def test_one_main_action(self):
        for settings in ({}, {'COASTAL_ANDROID_URL': PLAY}, {'COASTAL_APP_STORE_URL': APPLE, 'COASTAL_ANDROID_URL': PLAY}):
            self.assertEqual(site(**settings)[''].count('class="button main"'), 1)

    def test_a_mistyped_store_address_never_stops_the_schedules(self):
        with contextlib.redirect_stdout(io.StringIO()) as out:
            home = Reader(site(COASTAL_APP_STORE_URL='javascript:alert(1)', COASTAL_ANDROID_URL='https://play.google.com/"><script>')[''])
        self.assertIn('Coming soon', home.text)
        self.assertEqual(out.getvalue().count('::warning::'), 2)
        self.assertNotIn('alert', out.getvalue())

    def test_no_email_and_no_leftover_words(self):
        for path, text in site().items():
            self.assertNotRegex(text, r'mailto:|[\w.]+@[\w-]+\.\w|(?i:\bemail\b|\bdraft\b|test build|\bpending\b)', path)

    def test_addresses_become_links_without_their_full_stop(self):
        self.assertEqual(build.inline('Go to ag.nv.gov. Then **stop** & read.'),
                         'Go to <a href="https://ag.nv.gov">ag.nv.gov</a>. Then <strong>stop</strong> &amp; read.')
        self.assertIn('href="https://atg.wa.gov/file-complaint"', build.inline('Use atg.wa.gov/file-complaint.'))

    def test_the_schedule_files_stay_where_they_are(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            for name in ('v1/timetable/manifest.json', 'sf/v1/timetable/manifest.json'):
                (root / name).parent.mkdir(parents=True)
                (root / name).write_text('{}')
            build.write(root)
            for name in ('v1/timetable/manifest.json', 'sf/v1/timetable/manifest.json'):
                self.assertEqual((root / name).read_text(), '{}')
            self.assertEqual(sorted(p.parent.relative_to(root).as_posix() for p in root.rglob('index.html')),
                             sorted(name or '.' for name in PAGES))


if __name__ == '__main__':
    unittest.main()
