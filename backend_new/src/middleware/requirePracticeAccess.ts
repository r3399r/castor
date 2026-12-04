import { createMiddleware } from 'hono/factory';
import { hasPracticeAccess } from 'src/lib/beta';
import { ForbiddenError } from 'src/model/error';
import { UserEnv } from './requireUser';

/**
 * Gate for the closed-beta practice whitelist. Must run after
 * requireUser, whose resolved row it reads.
 *
 * Two separate checks for two different failures, the same reason
 * requireSubscription is not folded into requireUser: "who is asking"
 * and "are they invited" deserve different statuses, and a gate that
 * also authenticated would be one place for both to go wrong.
 *
 * 403 with `BETA_ACCESS_REQUIRED` rather than a bare 403, so the
 * frontend can tell "you are not on the invite list, here is how to
 * ask" apart from "something broke". It is distinct from
 * `SUBSCRIPTION_REQUIRED` because the remedy is different -- that one
 * sends the user to /subscription to pay, this one to /contact to ask
 * -- and because beta grants the first while withholding the second,
 * so a single code could not mean both.
 *
 * 401 would be wrong for the same reason it is wrong there: the caller
 * is authenticated and would be sent off to sign in again, landing
 * back here.
 *
 * Mounted on the exact path GET /api/question/adaptive, and applied
 * per-route to POST /api/reply -- a path gate rather than
 * `/api/reply/*`, because GET /api/reply is the user's own history and
 * someone off the list may read theirs (it is empty) rather than meet
 * an error on /reply. Outside BETA_MODE this passes everyone through;
 * see hasPracticeAccess in src/lib/beta.ts for why that is the safe
 * direction here and not the dangerous one.
 */
export const requirePracticeAccess = createMiddleware<UserEnv>(async (c, next) => {
  if (!hasPracticeAccess(c.get('user')))
    throw new ForbiddenError('Closed beta: practice is invite-only', 'BETA_ACCESS_REQUIRED');

  await next();
});
