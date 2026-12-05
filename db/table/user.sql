CREATE TABLE IF NOT EXISTS castor.user (
    id INT UNSIGNED AUTO_INCREMENT,
    firebase_uid VARCHAR(128) NOT NULL,
    email VARCHAR(255) NULL,
    name VARCHAR(255) NULL,
    avatar TEXT NULL,
    total_points INT UNSIGNED NOT NULL DEFAULT 0, -- spendable balance; decreases when spent
    lifetime_points INT UNSIGNED NOT NULL DEFAULT 0, -- only ever increases; leaderboard ranks on this
    -- Closed-beta whitelist. While BETA_MODE is on, only a user with
    -- this set may draw questions (GET /api/question/adaptive) or submit
    -- answers (POST /api/reply); everyone else can still sign in and
    -- read every free screen, and /adaptive shows them the invite
    -- notice. Outside BETA_MODE the column is not consulted at all, so
    -- ending beta needs no backfill -- see backend_new/src/lib/beta.ts.
    -- DEFAULT 0 because the whitelist is an invitation: a user created
    -- by POST /user/sync is not on it until an admin says so in
    -- /admin/user.
    beta TINYINT NOT NULL DEFAULT 0,
    last_login_at DATETIME(3) NULL,
    created_at DATETIME(3) NULL DEFAULT CURRENT_TIMESTAMP(3),
    updated_at DATETIME(3) NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    PRIMARY KEY (id),
    UNIQUE (email),
    UNIQUE (firebase_uid)
);
