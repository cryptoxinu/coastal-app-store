#!/usr/bin/env python3
"""Writes Coastal's web pages beside the schedule files. The legal pages come from shared/legal, the same files the
apps show, so the web and the apps can't differ. Standard library only.

  python3 -IB tools/site/build.py site

Two optional settings add store buttons to the home page: COASTAL_APP_STORE_URL and COASTAL_ANDROID_URL.
"""
import datetime, hashlib, html, json, os, pathlib, re, sys

HERE = pathlib.Path(__file__).resolve().parent
LEGAL = HERE.parents[1] / 'shared' / 'legal'
REPO = 'https://github.com/cryptoxinu/coastal-app-store'
MARK = ('<svg viewBox="22 22 64 64" aria-hidden="true"><path fill="none" stroke="#ff671d" stroke-width="7.76" stroke-linecap="round" '
        'd="M71.95 35.05A26.8 26.8 0 1 0 71.95 72.95M63.13 43.87A14.32 14.32 0 1 0 63.13 64.13M53 54H83.16"/></svg>')
ABOUT = {
    'terms': 'The agreement between you and the publisher of Coastal.',
    'safety': 'The dangers of riding with Coastal, and the claims you give up.',
    'privacy': 'What Coastal keeps on your phone, what leaves it, and how to delete it.',
    'health-data': 'How Coastal uses heart rate, workouts and your weight, and how to delete them.',
    'notices': 'Where you can ride, the battery recall, and where Coastal’s data comes from.',
}
SHORT = {'terms': 'Terms', 'safety': 'Risks', 'privacy': 'Privacy', 'health-data': 'Health data', 'notices': 'Notices'}
# The documents write addresses as plain text, because the apps show them that way.
ADDRESS = re.compile(r'(?<![\w/.@-])(?:https://)?(?:[a-z0-9-]+\.)+(?:gov|com|org|io)(?:/[\w./-]*\w/?)?')


def inline(text):
    parts, at = [], 0
    for match in ADDRESS.finditer(text):
        address = match[0]
        url = address if address.startswith('https://') else 'https://' + address
        parts += [html.escape(text[at:match.start()], quote=False), f'<a href="{html.escape(url)}">{html.escape(address)}</a>']
        at = match.end()
    out = ''.join(parts) + html.escape(text[at:], quote=False)
    return re.sub(r'\*\*(.+?)\*\*', r'<strong>\1</strong>', out)


def anchor(title):
    return re.sub(r'[^a-z0-9]+', '-', title.lower()).strip('-')


def body(markdown, date):
    """The same small set the apps read: two heading levels, paragraphs and lists, with bold."""
    out, items, lines = [], [], []

    def flush():
        if lines:
            out.append(f'<p>{inline(" ".join(lines))}</p>')
            lines.clear()
        if items:
            out.append('<ul>\n' + '\n'.join(f'<li>{inline(item)}</li>' for item in items) + '\n</ul>')
            items.clear()

    for line in map(str.strip, markdown.splitlines()):
        if line.startswith('- '):
            if lines:
                flush()
            items.append(line[2:])
            continue
        if not line or line.startswith('#') or items:
            flush()
        if line.startswith('## '):
            out.append(f'<h2 id="{anchor(line[3:])}">{inline(line[3:])}</h2>')
        elif line.startswith('# '):
            out.append(f'<h1>{inline(line[2:])}</h1>\n<p class="date">{date}</p>')
        elif line.startswith('#'):
            raise ValueError('a heading level the apps can’t show')
        elif line:
            lines.append(line)
    flush()
    return '\n'.join(out)


def documents():
    found = json.loads((LEGAL / 'manifest.json').read_text())['documents']
    if {doc['id'] for doc in found} != set(ABOUT):
        raise ValueError('the manifest lists other documents than this site knows')
    for doc in found:
        data = (LEGAL / (doc['id'] + '.md')).read_bytes()
        if hashlib.sha256(data).hexdigest() != doc['sha256']:
            raise ValueError(f"{doc['id']}.md doesn't match its manifest entry")
        yield doc, data.decode()


def page(path, title, about, content, wide=False):
    up = '../' if path else ''

    def link(target, name):
        here = ' aria-current="page"' if target == path else ''
        return f'<a href="{up}{target}/"{here}>{name}</a>'

    legal = '\n'.join(link(key, name) for key, name in SHORT.items())
    size = ' class="wide"' if wide else ''
    return f'''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'">
<meta name="referrer" content="no-referrer">
<meta name="theme-color" content="#0c0d0f">
<title>{html.escape(title)}</title>
<meta name="description" content="{html.escape(about)}">
<link rel="icon" href="data:image/svg+xml,{ICON}">
<style>
{(HERE / 'style.css').read_text()}</style>
</head>
<body>
<a class="skip" href="#main">Skip to the text</a>
<header{size}>
<a class="home" href="{up or './'}">{MARK}Coastal</a>
<nav aria-label="Main">{link('support', 'Support')}<a href="{REPO}">Source</a></nav>
</header>
<main id="main"{size}>
{content}
</main>
<footer>
<nav aria-label="Documents">
{legal}
</nav>
<p>Coastal is not affiliated with, sponsored by, or endorsed by Boosted or the owners of the Boosted marks.</p>
<p>This site has no trackers or cookies of ours. GitHub hosts it and receives your IP address.</p>
</footer>
</body>
</html>
'''


ICON = (MARK.replace(' aria-hidden="true"', ' xmlns="http://www.w3.org/2000/svg"').replace('"', "'")
        .replace('#', '%23').replace('<', '%3C').replace('>', '%3E'))


def store(name, pattern):
    """A store address, or nothing. A mistyped one is left out with a warning, because the schedules must still go out."""
    url = os.environ.get(name, '').strip()
    if url and not re.fullmatch(pattern, url):
        print(f'::warning::{name} is not an address this site expects. Its button was left out.')
        return ''
    return url


def get():
    apple = store('COASTAL_APP_STORE_URL', r'https://apps\.apple\.com/[\w./-]+')
    android = store('COASTAL_ANDROID_URL', r'https://play\.google\.com/store/apps/details\?id=[\w.]+|' + re.escape(REPO) + r'/releases/[\w./-]+')
    buttons = [(apple, 'Get it on the App Store'),
               (android, 'Get it on Google Play' if 'play.google.com' in android else 'Download for Android')]
    shown = [(url, name) for url, name in buttons if url]
    if not shown:
        return (f'<p><strong>Coming soon.</strong> There is no public release yet. You can read the source and build it yourself.</p>\n'
                f'<p><a class="button main" href="{REPO}">See the source</a></p>')
    # One ember action on a screen.
    return '<p>' + '\n'.join(f'<a class="button{"" if i else " main"}" href="{html.escape(url)}">{name}</a>'
                             for i, (url, name) in enumerate(shown)) + '</p>'


def fill(name, **values):
    """Every {{name}} must have a value, and every value must be used."""
    text = (HERE / name).read_text().strip()
    if set(re.findall(r'{{(\w+)}}', text)) != set(values):
        raise ValueError(f'{name} and its values differ')
    return re.sub(r'{{(\w+)}}', lambda match: values[match[1]], text)


def pages():
    yield '', page('', 'Coastal, a companion app for Boosted boards',
                   'See your Boosted board’s charge and estimated range, record rides and plan trips. Free and independent, for iPhone, Apple Watch and Android.',
                   fill('home.html', get=get()), wide=True)
    yield 'support', page('support', 'Coastal support',
                          'Help with pairing a Boosted board, distances, range, live times, your data and battery safety.', fill('support.html', repo=REPO))
    for doc, text in documents():
        day = datetime.date.fromisoformat(doc['effectiveDate'])
        date = f'Effective {day:%B} {day.day}, {day.year} · version {html.escape(doc["version"])}'
        yield doc['id'], page(doc['id'], f"{doc['title']} · Coastal", ABOUT[doc['id']], body(text, date))


def write(site):
    # Everything is made before anything is written, so a failure can't leave half a site.
    for path, text in list(pages()):
        folder = site / path
        folder.mkdir(parents=True, exist_ok=True)
        (folder / 'index.html').write_text(text, encoding='utf-8')


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    write(pathlib.Path(sys.argv[1]))
