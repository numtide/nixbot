-- The build that posted the status, NULL for a status of no build (the
-- approval gate). A commit that reused a build has no builds row of its
-- own, so this is the only link for reporting a restart to it. Not a
-- foreign key: the status outlives its build until retention.
ALTER TABLE commit_statuses ADD COLUMN build_id BIGINT;

CREATE INDEX commit_statuses_build ON commit_statuses (build_id);
