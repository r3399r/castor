-- A user's report that something is wrong with a question: the wrong
-- answer key, a typo in the stem, a broken explanation, a rendering
-- fault. Raised from the 作答記錄 page, where the user is looking at the
-- question and at their own attempt, which is why no screenshot field
-- exists: the server already knows which question and which attempt.
CREATE TABLE IF NOT EXISTS castor.question_report (
    id INT UNSIGNED AUTO_INCREMENT,
    user_id INT UNSIGNED NOT NULL,

    -- The question actually being reported. For a 題組 this is the
    -- sub-question, not the parent: the answer key and the explanation
    -- the user is disputing belong to the child, and a report filed
    -- against the parent could not say which of five sub-questions is
    -- wrong.
    question_id INT UNSIGNED NOT NULL,

    -- Mirrors reply.parent_id and user_wrong_question.parent_id: set when
    -- question_id is a child of a GROUP question, so a reviewer can pull
    -- the passage up without joining back through question. Derived by
    -- the server from the question row, never sent by the client.
    parent_id INT UNSIGNED NULL,

    -- Denormalised the same way reply.subject_id is, so reports can be
    -- counted per subject without a join. Also server-derived.
    subject_id INT UNSIGNED NOT NULL,

    -- ANSWER      -- the answer key is wrong
    -- CONTENT     -- the stem, the options or the figure is wrong
    -- EXPLANATION -- the explanation is wrong or contradicts the key
    -- DISPLAY     -- it renders broken (layout, formula, image)
    -- OTHER       -- anything else; the route requires `detail` for this one
    --
    -- VARCHAR rather than ENUM, like every other kind column here
    -- (point_transaction.type, payment_purchase.status): adding a kind
    -- must not be an ALTER on a table holding user-submitted text.
    kind VARCHAR(32) NOT NULL,

    -- What the user wrote. Required for OTHER, optional otherwise -- the
    -- four named kinds already say what to look at, and a mandatory essay
    -- is how a report button stops being used.
    detail TEXT NULL,

    -- open     -- nobody has looked at it
    -- resolved -- the question was fixed, or confirmed already correct
    -- rejected -- not a defect
    status VARCHAR(16) NOT NULL DEFAULT 'open',
    handled_at DATETIME(3) NULL,

    created_at DATETIME(3) NULL DEFAULT CURRENT_TIMESTAMP(3),
    updated_at DATETIME(3) NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),

    -- One *open* report per user per question, enforced here rather than
    -- in the handler -- the same generated-column trick as
    -- user_subscription.active_user_id and payment_order.active_user_id,
    -- and against the same kind of failure: a double-tapped 送出 button
    -- is the realistic way two identical reports get written, and a
    -- SELECT-then-INSERT in the route cannot stop it. MySQL has no
    -- partial index and UNIQUE ignores NULLs, so collapsing every
    -- non-open row to NULL leaves only the live ones competing.
    --
    -- Deliberately not UNIQUE(user_id, question_id): once a report is
    -- closed the user may find a second, different defect in the same
    -- question, and refusing that forever would be refusing a true
    -- report.
    open_user_question VARCHAR(32) GENERATED ALWAYS AS (
        IF(status = 'open', CONCAT(user_id, '-', question_id), NULL)
    ) STORED,

    PRIMARY KEY (id),
    FOREIGN KEY (user_id) REFERENCES user(id),
    FOREIGN KEY (question_id) REFERENCES question(id),
    FOREIGN KEY (parent_id) REFERENCES question(id),
    FOREIGN KEY (subject_id) REFERENCES subject(id),
    UNIQUE KEY unique_open_report (open_user_question),
    -- The review queue's own ordering: oldest open report first.
    INDEX idx_status_created (status, created_at),
    INDEX idx_question (question_id)
);
