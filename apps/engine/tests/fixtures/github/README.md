Synthetic GitHub REST responses for `acme/shop`, a made-up repo, recorded in the shape the API returns
(fields trimmed to what Sotto reads). The context tests serve them through a fake transport keyed by path.

`pulls-open.json` is the open pull request list (`/pulls?state=open`, newest first): a draft PR 57 whose checks
are `pr57-check-runs.json` (one failing, one running) and the current branch's PR 42.
