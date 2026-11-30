# Screenshot design review — BLOCKED

**Status: not reviewed. The screenshot artifacts could not be downloaded.**

- Commit: `d7b0210b85424cb26ca05b614069891143d59fa6` (PR #30)
- CI run: `46533142277` ("CI", completed, success)
- Artifacts found:
  - `screenshots-macos-26` (id 15432214768)
  - `screenshots-macos-15` (id 15431403649)

## What happened

`gh api repos/kadeclifton/notetaker/actions/artifacts/<id>/zip` redirects to Azure blob
storage. For both artifacts the redirect went to
`productionresultssa17.blob.core.windows.net`, not
`productionresultssa13.blob.core.windows.net` as expected. The session's egress proxy
refused that host (HTTP 403, "no rule or network setting allows this host"), so no
PNG or report.md was retrieved and no screenshot was opened.

No findings are reported. Nothing below should be read as "screens look right":
none of them were examined.

## To unblock

GitHub picks the `productionresultssaNN` storage host per run, so allowing one exact host
is fragile. Either:

1. Add `productionresultssa17.blob.core.windows.net` (and any other `productionresultssaNN`
   hosts that show up) to the environment's allowed hosts, then rerun the review, or
2. Have CI publish the screenshots somewhere already reachable, e.g. commit them to a
   branch or attach them to the PR as a comment, and point the review at that.
