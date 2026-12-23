"""Maintain a single GitHub Actions issue across schedule failures and recoveries."""
import json
import os
import subprocess

MARKER = '<!-- coastal-schedule-health -->'
TITLE = 'Transit schedules need attention'


def api(path: str, method: str = 'GET', body: dict | None = None) -> list:
    command = ['gh', 'api', '--method', method, path]
    if body is None:
        command.extend(['--paginate', '--slurp'])
    else:
        command.extend(['--input', '-', '--silent'])
    result = subprocess.run(command, input=json.dumps(body) if body else None, text=True,
                            stdout=subprocess.PIPE, check=True, timeout=90)
    return json.loads(result.stdout) if body is None else []


def report(warnings: list[str], run: str) -> None:
    path = 'repos/{owner}/{repo}/issues'
    pages = api(path + '?creator=github-actions%5Bbot%5D&state=all&per_page=100')
    issue = next((item for page in pages for item in page if 'pull_request' not in item
                  and item['user']['login'] == 'github-actions[bot]'
                  and (item.get('body') or '').startswith(MARKER)), None)
    if not warnings:
        if issue and issue['state'] == 'open':
            api(f"{path}/{issue['number']}", 'PATCH', {'state': 'closed'})
        return
    body = MARKER + '\n\n' + '\n'.join('- ' + message for message in warnings)
    body += f'\n\n[Check the Schedules run]({run}). Verify the published dates after recovery.'
    if issue:
        api(f"{path}/{issue['number']}", 'PATCH', {'body': body, 'state': 'open'})
    else:
        api(path, 'POST', {'title': TITLE, 'body': body})


if __name__ == '__main__':
    env = os.environ
    messages = json.loads(env.get('WARNINGS') or '[]')
    if env['COMPILE'] != 'success' or not env.get('WARNINGS'):
        messages.append('Schedule compilation did not complete.')
    elif env['PUBLISH'] != 'success':
        messages.append('Pages publication did not complete.')
    report(messages, f"{env['GITHUB_SERVER_URL']}/{env['GITHUB_REPOSITORY']}/actions/runs/{env['GITHUB_RUN_ID']}")
