"""Require a trusted current-head automated review without human approval."""
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request

CODEX = {'chatgpt-codex-connector', 'chatgpt-codex-connector[bot]'}
COPILOT = {'copilot-pull-request-reviewer', 'copilot-pull-request-reviewer[bot]', 'Copilot'}
RECEIPT = re.compile(r'<!-- codex-review-state:v1 (\{.*?\})\s*-->', re.DOTALL)
# Codex's per-review result comment when a review finds nothing.
CLEAN = re.compile(r'<!-- codex-review-receipt:v1 -->\s*Codex Review: Didn\'t find any major issues\.'
                   r'.*?\*\*Reviewed commit:\*\* `([0-9a-f]{7,40})`', re.DOTALL)
QUERY = '''query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){pullRequest(number:$number){headRefOid comments(last:100){nodes{author{login __typename} body createdAt}} reviews(last:100){nodes{author{login __typename} state commit{oid} submittedAt}} reviewThreads(first:100){nodes{isResolved} pageInfo{hasNextPage}}}}}'''


def trusted(item, logins):
    """Return whether a metadata author is an allowed GitHub bot actor."""
    author = item.get('author') or {}
    return author.get('__typename') == 'Bot' and author.get('login') in logins


def clean_result_is_latest(pull_request, expected_head):
    """Return whether Codex's newest result for this head is a clean one.

    Codex sometimes completes a clean review but leaves the findings fields of its state
    receipt null. Its result comment for that review still says it found nothing; accept
    that only when no Codex findings review on the same head came after it.
    """
    clean_at = None
    for comment in pull_request['comments']['nodes']:
        if not trusted(comment, CODEX):
            continue
        match = CLEAN.search(comment.get('body') or '')
        if match and expected_head.startswith(match[1]) and comment.get('createdAt'):
            clean_at = max(clean_at or '', comment['createdAt'])
    if clean_at is None:
        return False
    for review in pull_request['reviews']['nodes']:
        if trusted(review, CODEX) and (review.get('commit') or {}).get('oid') == expected_head:
            if not review.get('submittedAt') or review['submittedAt'] >= clean_at:
                return False
    return True


def evaluate(pull_request, expected_head):
    """Return (accepted, reason) for bounded trusted GitHub metadata.

    Missing receipts, incomplete thread pagination, stale heads and unresolved
    threads fail closed. No content from the PR is executed.
    """
    if pull_request.get('headRefOid') != expected_head:
        return False, 'The PR head changed; run CI on the current commit.'
    threads = pull_request['reviewThreads']
    if threads['pageInfo']['hasNextPage']:
        return False, 'More than 100 review threads exist; inspect all threads before retrying.'
    if any(not thread['isResolved'] for thread in threads['nodes']):
        return False, 'Resolve every review thread and rerun CI Gate.'
    for comment in reversed(pull_request['comments']['nodes']):
        if not trusted(comment, CODEX):
            continue
        match = RECEIPT.search(comment['body'])
        if not match:
            continue
        try:
            review = json.loads(match[1]).get('code_review', {})
        except (ValueError, TypeError):
            continue
        if review.get('commit_sha') != expected_head:
            continue
        if review.get('status') == 'completed' and review.get('has_unresolved_findings') is False:
            return True, 'Current-head automated review is clean.'
        if (review.get('status') == 'completed' and review.get('has_unresolved_findings') is None
                and review.get('has_any_findings') is None
                and clean_result_is_latest(pull_request, expected_head)):
            return True, 'Current-head automated review is clean.'
        return False, 'Address the current Codex review findings and request a fresh review.'
    for review in reversed(pull_request['reviews']['nodes']):
        if trusted(review, COPILOT) and (review.get('commit') or {}).get('oid') == expected_head:
            if review['state'] in ('APPROVED', 'COMMENTED'):
                return True, 'Current-head automated review is clean.'
            return False, 'Address the current Copilot review findings and request a fresh review.'
    return False, 'Request automated review on the current commit, then rerun CI Gate.'


def fetch(repository, number, token):
    """Read metadata from GitHub with a read-only Actions token; preserve API errors."""
    owner, name = repository.split('/')
    payload = {'query': QUERY, 'variables': {'owner': owner, 'name': name, 'number': number}}
    request = urllib.request.Request('https://api.github.com/graphql', json.dumps(payload).encode(),
                                     {'Authorization': 'Bearer ' + token, 'Content-Type': 'application/json'})
    with urllib.request.urlopen(request, timeout=30) as response:
        result = json.load(response)
    if result.get('errors'):
        raise ValueError('GitHub metadata query failed: ' + json.dumps(result['errors']))
    return result['data']['repository']['pullRequest']


def select_pull_request(rows, expected_head):
    """Resolve exactly one open PR for a dispatched head; ambiguity fails closed."""
    matching = [row['number'] for row in rows
                if row.get('state') == 'open' and (row.get('head') or {}).get('sha') == expected_head]
    if len(rows) >= 100 or len(matching) != 1:
        raise ValueError('Could not resolve exactly one open PR for this commit; run the PR workflow or provide its number')
    return matching[0]


def resolve_pull_request(repository, expected_head, token):
    """Read associated PR metadata for a workflow_dispatch commit."""
    if not re.fullmatch(r'[0-9a-f]{40}', expected_head):
        raise ValueError('Expected an exact 40-character commit SHA')
    url = f'https://api.github.com/repos/{repository}/commits/{expected_head}/pulls?per_page=100'
    request = urllib.request.Request(url, headers={
        'Authorization': 'Bearer ' + token, 'Accept': 'application/vnd.github+json'})
    with urllib.request.urlopen(request, timeout=30) as response:
        rows = json.load(response)
    return select_pull_request(rows, expected_head)


def main():
    """Poll briefly for review completion; never request a human approval."""
    deadline = time.monotonic() + 180
    reason = 'Automated review is pending.'
    try:
        number = os.environ.get('PULL_REQUEST', '')
        if not number:
            number = resolve_pull_request(os.environ['REPOSITORY'], os.environ['HEAD_SHA'], os.environ['GH_TOKEN'])
        while True:
            data = fetch(os.environ['REPOSITORY'], int(number), os.environ['GH_TOKEN'])
            accepted, reason = evaluate(data, os.environ['HEAD_SHA'])
            if accepted:
                print(reason)
                return 0
            if time.monotonic() >= deadline:
                print('::error::' + reason)
                return 1
            print(reason, flush=True)
            time.sleep(10)
    except (ValueError, KeyError, TypeError, urllib.error.URLError) as error:
        print('::error::Could not verify automated review: ' + str(error) + '. Check GitHub access and rerun CI Gate.')
        return 1


if __name__ == '__main__':
    sys.exit(main())
