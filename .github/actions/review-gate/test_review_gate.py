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


def receipt(unresolved=False, sha='abc', author='chatgpt-codex-connector'):
    import json
    state = {'code_review': {'commit_sha': sha, 'status': 'completed',
                             'has_unresolved_findings': unresolved}}
    return {'author': {'login': author, '__typename': 'Bot'},
            'body': '<!-- codex-review-state:v1 ' + json.dumps(state) + ' -->'}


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
