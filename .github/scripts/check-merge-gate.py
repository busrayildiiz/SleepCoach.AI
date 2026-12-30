"""Fail closed: only full validation of this revision can approve a merge."""
import os
import re
import sys


def approved(classification, full_required, full_result, *, event='', ref='', reused=''):
    if reused:
        return (event == 'push' and ref == 'refs/heads/main'
                and re.fullmatch(r'[1-9][0-9]*', reused) is not None
                and (classification, full_required, full_result) == ('success', 'true', 'skipped'))
    return (classification, full_required, full_result) == ('success', 'true', 'success')


if __name__ == '__main__':
    if not approved(os.environ['CLASSIFY_RESULT'], os.environ['FULL_REQUIRED'], os.environ['FULL_RESULT'],
                    event=os.getenv('GITHUB_EVENT_NAME'), ref=os.getenv('GITHUB_REF'),
                    reused=os.getenv('REUSED_RUN')):
        sys.exit('Merge blocked: full validation on both simulators must succeed for this revision.')
