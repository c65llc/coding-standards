"""Regression tests for trusted current-head review receipts."""
import copy
import importlib.util
import pathlib
import unittest

spec = importlib.util.spec_from_file_location('review_gate', pathlib.Path(__file__).with_name('review_gate.py'))
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)


def fixture():
    return {'headRefOid': 'abc', 'comments': {'nodes': []}, 'reviews': {'nodes': []},
            'reviewThreads': {'nodes': [], 'pageInfo': {'hasNextPage': False}}}


def receipt(unresolved=False, sha='abc', author='chatgpt-codex-connector', any_findings=None):
    import json
    if sha == 'abc' and unresolved is None:
        sha = HEAD
    state = {'code_review': {'commit_sha': sha, 'status': 'completed',
                             'has_unresolved_findings': unresolved}}
    if unresolved is None:
        state['code_review']['has_any_findings'] = any_findings
    return {'author': {'login': author, '__typename': 'Bot'},
            'body': '<!-- codex-review-state:v1 ' + json.dumps(state) + ' -->'}


HEAD = 'eaf3af529b102303551014809a949d5d8126159a'
CODEX_BOT = {'login': 'chatgpt-codex-connector[bot]', '__typename': 'Bot'}


def clean_result(sha=HEAD[:10], author='chatgpt-codex-connector[bot]', at='2026-12-19T20:07:52Z'):
    body = ('<!-- codex-review-receipt:v1 -->\n\nCodex Review: Didn\'t find any major issues. :rocket:\n\n'
            '**Reviewed commit:** `' + sha + '`\n\n<details> <summary>About Codex</summary></details>')
    return {'author': {'login': author, '__typename': 'Bot'}, 'body': body, 'createdAt': at}


def with_head(data, head):
    data['headRefOid'] = head
    return data


class ReviewGateTests(unittest.TestCase):
    def test_accepts_current_clean_receipt_without_a_human_approval(self):
        data = fixture()
        data['comments']['nodes'] = [receipt()]
        self.assertEqual(gate.evaluate(data, 'abc'), (True, 'Current-head automated review is clean.'))

    def test_rejects_stale_spoofed_unresolved_or_incomplete_receipts(self):
        for comment in [receipt(sha='old'), receipt(author='author'), receipt(True),
                        {'author': {'login': 'chatgpt-codex-connector', '__typename': 'User'},
                         'body': receipt()['body']},
                        {'author': receipt()['author'], 'body': '<!-- codex-review-state:v1 {} -->'}]:
            with self.subTest(comment=comment):
                data = fixture()
                data['comments']['nodes'] = [comment]
                self.assertFalse(gate.evaluate(data, 'abc')[0])

    def test_latest_receipt_controls_current_head(self):
        data = fixture()
        data['comments']['nodes'] = [receipt(), receipt(True)]
        self.assertFalse(gate.evaluate(data, 'abc')[0])

    def test_unresolved_threads_and_incomplete_pagination_fail_closed(self):
        for change in [{'nodes': [{'isResolved': False}], 'pageInfo': {'hasNextPage': False}},
                       {'nodes': [], 'pageInfo': {'hasNextPage': True}}]:
            data = fixture()
            data['comments']['nodes'] = [receipt()]
            data['reviewThreads'] = change
            self.assertFalse(gate.evaluate(data, 'abc')[0])

    def test_stale_caller_fails(self):
        data = fixture()
        data['comments']['nodes'] = [receipt()]
        self.assertFalse(gate.evaluate(data, 'old')[0])

    def test_null_receipt_with_latest_clean_result_is_accepted(self):
        data = with_head(fixture(), HEAD)
        data['comments']['nodes'] = [receipt(None), clean_result()]
        self.assertEqual(gate.evaluate(data, HEAD), (True, 'Current-head automated review is clean.'))

    def test_null_receipt_without_a_clean_result_fails_closed(self):
        for comments in [[receipt(None)],
                         [receipt(None), clean_result(sha='0000000000')],
                         [receipt(None), clean_result(author='author')],
                         [receipt(None), {'author': CODEX_BOT, 'createdAt': '2026-12-19T20:00:00Z',
                                          'body': '<!-- codex-review-receipt:v1 -->\n\n### Codex Review'}]]:
            with self.subTest(comments=comments):
                data = with_head(fixture(), HEAD)
                data['comments']['nodes'] = comments
                self.assertFalse(gate.evaluate(data, HEAD)[0])

    def test_null_receipt_fails_when_a_findings_review_came_after_the_clean_result(self):
        data = with_head(fixture(), HEAD)
        data['comments']['nodes'] = [receipt(None), clean_result(at='2026-12-19T20:00:00Z')]
        data['reviews']['nodes'] = [{'author': CODEX_BOT, 'state': 'COMMENTED', 'commit': {'oid': HEAD},
                                     'submittedAt': '2026-12-19T20:05:00Z'}]
        self.assertFalse(gate.evaluate(data, HEAD)[0])
        data['reviews']['nodes'][0]['submittedAt'] = '2026-12-19T19:55:00Z'
        self.assertTrue(gate.evaluate(data, HEAD)[0])

    def test_null_receipt_with_findings_known_is_not_rescued(self):
        data = with_head(fixture(), HEAD)
        data['comments']['nodes'] = [receipt(None, any_findings=True), clean_result()]
        self.assertFalse(gate.evaluate(data, HEAD)[0])

    def test_completed_copilot_review_is_accepted_but_changes_requested_is_not(self):
        for state, accepted in [('COMMENTED', True), ('APPROVED', True), ('CHANGES_REQUESTED', False)]:
            data = fixture()
            data['reviews']['nodes'] = [{'author': {'login': 'copilot-pull-request-reviewer', '__typename': 'Bot'},
                                        'state': state, 'commit': {'oid': 'abc'}}]
            self.assertEqual(gate.evaluate(data, 'abc')[0], accepted)



class DispatchedReviewTests(unittest.TestCase):
    def test_resolves_only_the_open_pr_for_the_exact_dispatched_head(self):
        rows = [
            {'number': 1, 'state': 'closed', 'head': {'sha': 'abc'}},
            {'number': 2, 'state': 'open', 'head': {'sha': 'old'}},
            {'number': 3, 'state': 'open', 'head': {'sha': 'abc'}},
        ]
        self.assertEqual(gate.select_pull_request(rows, 'abc'), 3)

    def test_missing_or_ambiguous_pr_fails_closed(self):
        for rows in [[], [{'number': n, 'state': 'open', 'head': {'sha': 'abc'}} for n in [1, 2]],
                     [{'number': n, 'state': 'closed', 'head': {'sha': 'abc'}} for n in range(100)]]:
            with self.subTest(rows=rows):
                with self.assertRaises(ValueError):
                    gate.select_pull_request(rows, 'abc')


if __name__ == '__main__':
    unittest.main()
