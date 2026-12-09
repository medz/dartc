# Pull request check routing preview

This preview validates the pull request evidence with Git and Python, without
setting up Dart or running a native job. It reports the PR, exact checkout
head, and target branch and SHA from the event. A title or body edit with no
other recorded changes is a metadata candidate. Retargets and ambiguous edits
are fresh-check candidates. The preview compares against the base from the
current event in both cases.

A metadata candidate is not proof that a previous run tested the same input:
the target branch can move without a base change in the edit. The preview does
not reuse a run, cancel one, or publish a code or native verdict. The existing
`Dart code rules` and `Verify native evidence` jobs remain authoritative and
unchanged. This first rollout does not reduce their runner use yet.

## Verify the preview

```sh
python3 -B -m unittest discover -s tool -p check_evidence_test.py
python3 -B tool/check_evidence.py pr-preview "$GITHUB_EVENT_PATH"
```

On a draft, compare the preview and the existing workflow for:

- A valid title or body edit and an edit with an invalid evidence link.
- An edit while the existing code check is pending, and one while it is
  failing. The preview did not verify either code check.
- A retarget at the same head, including a target with a different diff.
- A synchronize event at a new head.

Record the workflow run and attempt, PR head, base branch and SHA, and named
check conclusions. Verify the two required checks are unchanged by the preview
and that no Dart or native job runs in the preview itself. Roll back by removing
the preview workflow; there is no branch protection change to undo.

## Before changing a required check

[GitHub's required-check rules](https://docs.github.com/en/pull-requests/how-tos/merge-and-close-pull-requests/troubleshooting-required-status-checks)
can accept a conditionally skipped job and ignore an older run when a newer
run of the same workflow exists on the commit. Do not replace either required
job with a skip or select the latest successful run while ignoring a newer
pending or failing attempt. A future cutover needs verified receipts bound to
the exact PR, head, base, workflow, run attempt, test selection, toolchain, and
target, plus hosted proof that the new route preserves those checks.
