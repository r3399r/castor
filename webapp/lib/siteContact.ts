/**
 * Who the agreement is with, and how a user reaches us.
 *
 * All three of /contact, /terms and /privacy name these, which is why
 * they are here rather than typed into each page: a window that
 * disagrees with itself between the contact page and the privacy page
 * is an error nobody reports -- they just stop writing.
 *
 * **There is deliberately no published email address.** Every request
 * comes through the form, decided 2026-12-02. The form is the better
 * intake for the two things that cost the most time -- it collects the
 * reporter's Google-verified email, which is the account key
 * (`user.email` is the UNIQUE column everything is looked up by), and it
 * makes the fields a reply needs into required questions instead of a
 * polite request on a page.
 *
 * That is still true of **support**. The closed-beta invite is the one
 * request with other routes, added 2026-12-06: the Facebook page's own
 * announcement post asks the reader to message the page, and the Threads
 * account below takes the same message. Both are social accounts rather
 * than a mailbox, so neither reopens the question the paragraph above
 * settled -- and neither collects the Google-verified email the form
 * does, which is why they are for the invite and not for a 個資法
 * request or an account problem.
 *
 * The cost of having no second channel, stated here so it is a known
 * trade and not a surprise: the form needs a Google sign-in, so someone
 * who cannot sign in -- a broken account, a deleted one, a person whose
 * 個資法 request is precisely that their account be removed and who no
 * longer has it -- has no way to reach us at all. If a mailbox ever
 * exists, the place to add it back is the contact clause in /terms and
 * /privacy, not just this file.
 */
export const OPERATOR_NAME = 'celestial studio'
export const SERVICE_NAME = '學益 Learn for Good'

/**
 * The published form, as its own `/viewform` URL.
 *
 * Not the `?usp=publish-editor` link the form editor hands out: that
 * query parameter is an artefact of the editor's share box. A `forms.gle`
 * short link would work too; this spelling is kept because it is the one
 * that shows what it points at.
 *
 * Empty string is a supported state: /contact renders its guidance
 * without the button rather than linking nowhere, so this file can ship
 * before a form exists.
 */
export const SUPPORT_FORM_URL =
  'https://docs.google.com/forms/d/e/1FAIpQLSe79omkRUwkd3AMYO-ChIacjm-S-oHK988zmkJ-DBzJSxJrLg/viewform'

/** 回覆的目標時間。寫出來是為了讓等待有邊界，不是服務承諾。 */
export const SUPPORT_REPLY_WINDOW = '3 個工作日'

/**
 * The 粉絲專頁 post that explains the closed beta.
 *
 * Linked from the only place a user off the invite list is ever told
 * about it -- the 封閉測試中 dialog on /adaptive. The post is where the
 * announcement is kept: what beta opens, who is on the list, and how to
 * ask to join, which it does by asking the reader to message the page.
 * Keeping that text on Facebook rather than in this bundle is the point
 * -- the webapp is a static export, so a notice written here would
 * change only on a deploy, and this one moves faster than releases do.
 *
 * A `/share/p/` link, the one Facebook's own share box hands out. It
 * reaches the post without the login overlay a `/photo/?fbid=...`
 * permalink shows a signed-out reader, which matters because most
 * people who meet this dialog are not in a Facebook session. A
 * `/<page>/posts/<id>` link would serve as well; what must not go here
 * is the URL the composer leaves in the address bar after publishing.
 *
 * Changing this constant **is a webapp deploy** -- `next build` inlines
 * it into the export. That is the whole reason the dialog says as little
 * as it can and sends the reader to the post for the rest.
 */
export const BETA_ANNOUNCEMENT_URL =
  'https://www.facebook.com/share/p/1CSMApGAWn/'

/**
 * The Threads account, offered beside the Facebook page for the same
 * request.
 *
 * `ddddrawer` is the account the service's share posts are written from,
 * so a message there reaches the same person as a message to the page.
 * The handle and the URL are derived from one value rather than typed
 * twice, because a link whose text and target disagree is the kind of
 * error that survives review.
 *
 * `threads.com` and not `threads.net`: both resolve, and this is the one
 * Threads itself serves now.
 */
export const THREADS_HANDLE = 'ddddrawer'
export const THREADS_URL = `https://www.threads.com/@${THREADS_HANDLE}`
