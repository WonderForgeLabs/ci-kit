Your review of {{REPO}} pull request {{PR_NUMBER}} ended without posting its summary
comment, so the merge gate has nothing to grade. Post it now.

Do not start the review again. Write it from what you already found in this session,
with the three sections `## Blocking`, `## Docs and comments` and `## Non-blocking`,
each present (`None.` when empty). Put each part of the change that you did not read
under `## Blocking`, as one finding titled "Not reviewed", so that the gate does not
pass a change nobody read. The last line must be exactly:

    <!-- claude-review-sha: {{HEAD_SHA}} -->

Post it as one top-level comment, in a single Bash call:

  gh pr comment {{PR_NUMBER}} --repo {{REPO}} --body-file - <<'CLAUDE_REVIEW_EOF'
  <your review, ending with the marker line above>
  CLAUDE_REVIEW_EOF

Use no `$(...)`, no redirection and no file: they are denied. Put the closing
`CLAUDE_REVIEW_EOF` alone on its line.
