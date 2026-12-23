"""Stage a complete Pages site. A region's failed build keeps its last good manifest and parts."""
import hashlib, json, os, pathlib, re, shutil, subprocess, sys, tarfile, tempfile, urllib.error, urllib.request

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import compile as compiler
import ctt


def restore(url, directory):
    """Only copy content-addressed parts named by the live manifest."""
    try:
        with urllib.request.urlopen(url + '/manifest.json', timeout=30) as response:
            body = response.read(65536)
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return False
        raise
    manifest = json.loads(body)
    (directory / 'parts').mkdir(parents=True)
    for entry in manifest['parts']:
        path = entry['path']
        if not re.fullmatch(r'parts/[0-9a-f]{64}\.ctt\.z', path) or path != f"parts/{entry['sha256']}.ctt.z":
            raise ValueError('invalid published part path')
        with urllib.request.urlopen(url + '/' + path, timeout=45) as response:
            data = response.read(16 << 20)
        if hashlib.sha256(data).hexdigest() != entry['sha256']:
            raise ValueError('published part digest mismatch')
        (directory / path).write_bytes(data)
    (directory / 'manifest.json').write_bytes(body)
    return True


def rebuild(key, region, scratch, previous, assets):
    archive, cache, output = scratch / region['archive'], scratch / 'cache', scratch / 'new'
    cache.mkdir()
    if archive.name in assets:
        subprocess.run(['gh', 'release', 'download', 'transit-sources', '--pattern', archive.name,
                        '--output', archive], check=True, timeout=100)
        with tarfile.open(archive) as source:
            source.extractall(cache, filter='data')
    elif previous.exists():
        raise ValueError('source archive missing for published region')

    backup = cache / 'published'
    if not previous.exists() and (backup / 'manifest.json').exists():
        shutil.copytree(backup, previous)
    today = compiler.local_today(region)
    subprocess.run([sys.executable, '-IB', HERE / 'compile.py', '--region', key, '--cache', cache,
                    '--previous', previous, '--out', output, '--today', str(compiler.number(today))],
                   check=True, timeout=600)
    manifest = ctt.verify(output, compiler.number(today))
    if {part['part'] for part in manifest['parts']} != set(region['parts']):
        raise ValueError('incomplete generation')
    # Keep just the current generation in the backup, not a growing chain of older parts.
    if backup.exists() and all(item.get('reused') for item in json.loads((output / 'report.json').read_text()).values()):
        return output
    if backup.exists():
        shutil.rmtree(backup)
    shutil.copytree(output, backup)
    with tarfile.open(archive, 'w') as target:
        target.add(cache, arcname='.')
    subprocess.run(['gh', 'release', 'upload', 'transit-sources', archive, '--clobber'], check=True, timeout=100)
    return output


def expiry(key: str, parts: list[dict], today) -> list[str]:
    messages = []
    for part in parts:
        end = compiler.day(part['validThrough'])
        if (end - today).days <= 10:
            messages.append(f"{key} {part['part']} schedule ends {end.isoformat()}.")
    return messages


def stage(key, region, site, assets, warnings):
    destination = site / region['path']
    with tempfile.TemporaryDirectory() as tmp:
        scratch = pathlib.Path(tmp)
        previous = scratch / 'previous'
        url = os.environ['SITE'] + '/' + region['path']
        try:
            restore(url, previous)
        except (OSError, ValueError, KeyError) as error:
            warnings.append(f'{key} could not restore the published schedule.')
            print(f'::warning::{key} could not restore Pages ({error}). Trying the release backup.')
            if previous.exists():
                shutil.rmtree(previous)
            if region['archive'] not in assets:
                raise
        try:
            output = rebuild(key, region, scratch, previous, assets)
        except (OSError, ValueError, KeyError, tarfile.TarError, subprocess.SubprocessError) as error:
            warnings.append(f'{key} update failed.')
            print(f'::warning::{key} update failed ({error}). Keeping the previous schedule.')
            if previous.exists():
                output = previous
            elif region['archive'] not in assets:
                return False  # First publication of a new region failed.
            else:
                raise  # Never delete a region if both copies are unavailable.
        if output != previous and previous.exists():
            # Phones may still be reading yesterday's manifest.
            shutil.copytree(previous / 'parts', output / 'parts', dirs_exist_ok=True)
        shutil.copytree(output, destination)
        return True


if __name__ == '__main__':
    assets = subprocess.check_output(['gh', 'release', 'view', 'transit-sources', '--json', 'assets',
                                      '--jq', '.assets[].name'], text=True, timeout=60).splitlines()
    warnings = []
    site = pathlib.Path('site')
    published = False
    for key, region in compiler.REGIONS.items():
        if stage(key, region, site, assets, warnings):
            published = True
            manifest = json.loads((site / region['path'] / 'manifest.json').read_text())
            for message in expiry(key, manifest['parts'], compiler.local_today(region)):
                print(f'::warning::{message}')
                warnings.append(message)
    if 'GITHUB_OUTPUT' in os.environ:
        with open(os.environ['GITHUB_OUTPUT'], 'a') as stream:
            print('warnings=' + json.dumps(warnings), file=stream)
    if not published:
        sys.exit('No schedules to publish')
