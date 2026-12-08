CREATE TABLE IF NOT EXISTS castor.question (
    id INT UNSIGNED AUTO_INCREMENT,
    uuid VARCHAR(36) NOT NULL,
    subject_id INT UNSIGNED NOT NULL,
    parent_id INT UNSIGNED NULL,
    fb_post_id VARCHAR(255) NULL,
    -- "the caption of the post above no longer matches this question".
    -- Set by every question edit route, cleared by the Facebook poller
    -- once it has rewritten that post's text (Graph API supports editing
    -- a post's message, but has no endpoint that replaces a published
    -- photo -- a content edit drops fb_post_id and re-posts instead).
    --
    -- Only acted on where fb_post_id IS NOT NULL, and only on a
    -- top-level row: the caption is built from the parent's own
    -- category/subject/exam/tag/concept links, so an edit to a child
    -- marks its parent. Set on a not-yet-posted question it is harmless
    -- and is cleared by the post itself.
    fb_caption_dirty TINYINT NOT NULL DEFAULT 0,
    is_group TINYINT NOT NULL DEFAULT 0,
    -- Visibility gate: controls whether a question reaches users
    -- (question/adaptive, question/count, the Facebook auto-poster).
    -- The API creates questions with this set to 1, because review
    -- happens in the admin preview before submission; the column default
    -- stays 0 so a hand-written INSERT does not publish by accident.
    -- A group's children carry the same value as their parent, but only
    -- the parent is ever filtered on -- children are reached through it.
    enabled TINYINT NOT NULL DEFAULT 0,
    type VARCHAR(255) NOT NULL, -- GROUP, SINGLE, MULTIPLE, TRUE_FALSE, FILL, CLOZE
    sort_order INT NULL, -- for GROUP
    content TEXT NULL,
    options VARCHAR(255) NULL, -- A|B|C|D or True|False or 0|1|2|3
    answer VARCHAR(255) NULL, -- A or OXOX or True or 301
    difficulty TINYINT UNSIGNED NOT NULL, -- 1~10
    attemp_count INT UNSIGNED NOT NULL DEFAULT 0,
    scoring_total DOUBLE NOT NULL DEFAULT 0, -- scoring_rate = scoring_total / attemp_count
    adjusted_difficulty DOUBLE NOT NULL, -- difficulty adjusted by user reply
    duration_p5_ms INT UNSIGNED NULL, -- 5th percentile of reply.duration_ms for this question; NULL until computed in batch
    duration_median_ms INT UNSIGNED NULL, -- median of reply.duration_ms for this question; NULL until enough samples exist (see questionStat.ts)
    created_at DATETIME(3) NULL DEFAULT CURRENT_TIMESTAMP(3),
    updated_at DATETIME(3) NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    PRIMARY KEY (id),
    UNIQUE (uuid),
    FOREIGN KEY (subject_id) REFERENCES castor.subject(id),
    FOREIGN KEY (parent_id) REFERENCES castor.question(id),
    INDEX idx_subject_difficulty (subject_id, adjusted_difficulty)
);