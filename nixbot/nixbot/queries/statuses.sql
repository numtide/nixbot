-- The last status posted per commit and context (status.py).

-- name: GetCommitStatus :one
SELECT state, attr, run_id FROM commit_statuses
WHERE project_id = $1 AND sha = $2 AND context = $3;

-- name: UpsertCommitStatus :exec
INSERT INTO commit_statuses (project_id, sha, context, state, attr, run_id, build_id)
VALUES ($1, $2, $3, $4, $5, $6, $7)
ON CONFLICT (project_id, sha, context)
DO UPDATE SET state = EXCLUDED.state, attr = EXCLUDED.attr,
              run_id = EXCLUDED.run_id, build_id = EXCLUDED.build_id,
              updated_at = now();

-- name: UnsettledCommitStatuses :many
-- Failed ones, and attributes that a restart set to pending.
SELECT context, state, attr FROM commit_statuses
WHERE project_id = $1 AND sha = $2
  AND (state = 'failure' OR (state = 'pending' AND attr IS NOT NULL));

-- name: OtherShasOfBuild :many
-- Commits other than `sha` whose `context` was last posted by the build.
SELECT sha FROM commit_statuses
WHERE project_id = $1 AND build_id = $2 AND sha <> $3 AND context = $4
ORDER BY sha;

-- name: LatestBuildForSha :one
SELECT id FROM builds WHERE project_id = $1 AND commit_sha = $2
ORDER BY id DESC LIMIT 1;
