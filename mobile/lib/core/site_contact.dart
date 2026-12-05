/// Who the agreement is with, and how a user reaches us.
///
/// Ported from `webapp/lib/siteContact.ts`. All three of the contact, terms
/// and privacy screens name these, which is why they are here rather than
/// typed into each screen: a window that disagrees with itself between the
/// contact screen and the privacy screen is an error nobody reports -- they
/// just stop writing.
///
/// **There is deliberately no published email address.** Every request comes
/// through the form, decided 2026-12-02. The form is the better intake for
/// the two things that cost the most time -- it collects the reporter's
/// Google-verified email, which is the account key (`user.email` is the
/// UNIQUE column everything is looked up by), and it makes the fields a
/// reply needs into required questions instead of a polite request on a
/// page.
///
/// The cost of having no second channel, stated here so it is a known trade
/// and not a surprise: the form needs a Google sign-in, so someone who
/// cannot sign in -- a broken account, a deleted one, a person whose 個資法
/// request is precisely that their account be removed and who no longer has
/// it -- has no way to reach us at all. If a mailbox ever exists, the place
/// to add it back is the contact clause in the terms and privacy screens,
/// not just this file.
library;

const String kOperatorName = 'celestial studio';
const String kServiceName = '學益 Learn for Good';

/// The published form, as its own `/viewform` URL.
///
/// Not the `?usp=publish-editor` link the form editor hands out: that query
/// parameter is an artefact of the editor's share box.
///
/// Empty string is a supported state: the contact screen renders its
/// guidance without the button rather than linking nowhere.
const String kSupportFormUrl =
    'https://docs.google.com/forms/d/e/1FAIpQLSe79omkRUwkd3AMYO-ChIacjm-S-oHK988zmkJ-DBzJSxJrLg/viewform';

/// 回覆的目標時間。寫出來是為了讓等待有邊界，不是服務承諾。
const String kSupportReplyWindow = '3 個工作日';

/// The public site, for a link out to a page the app does not carry.
///
/// The terms, privacy and contact screens are native here, so this is not
/// used for those. It is the 討論區 link's sibling: a place to send someone
/// when the answer genuinely is on the web.
String publicPageUrl(String path) => path.startsWith('http')
    ? path
    : 'https://learnforgood.celestialstudio.net$path';
