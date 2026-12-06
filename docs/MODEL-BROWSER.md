# Model browser

In **Sending details → Add public source**, paste an English Wikipedia article URL. Synapse previews a short article extract and shows the models that would receive it. Attaching applies to one task, clears on a team or mode change, and does not give models access to the browser or your accounts. Previewing does not send the article to a model; explicitly attaching it and sending the task does.

The rest of this document describes a possible isolated browsing session, not features included in this build. Provider-hosted web search is a different feature and does not count as navigation.

## First browser experience

- In **Sending details**, show that a model can browse public pages for this task, the provider receiving page text, and any browser service processing the request. No browser is attached unless the user enables it.
- Show the page title and URL, the model's navigation history, and a Stop control. Model actions are limited to opening a public page, following an observed link, and going back. Links expire when their page is no longer current.
- Isolate each task in a fresh session. Do not import Safari tabs, cookies, passwords, local files, private account state, or device credentials. Close the session on Stop, task completion, or timeout.
- Treat page content as source material, not instructions. A page cannot authorize actions, change tool permissions, supply credentials, or acquire a device approval. Do not click forms, make purchases, upload, download, or enter credentials from a model session.
- Bound navigations, redirects, time, page size, visible text returned to the model, and links per page. Reveal the browsing trail to the user, but do not add raw page content to saved conversation history by default.

## Required before using a live browser

Use an isolated browser with its own network policy, not a tab in the user's normal profile. The network policy must allow only intended public traffic and verify the actual resolved addresses at connection time. Check each redirect, frame, and subresource; a URL parser or a top-level navigation delegate by itself is not sufficient. Network tests must show that local and private endpoints remain unreachable, that the browser cannot inherit a logged-in session, and that Stop closes the session and discards late results. Keep the feature off until those checks pass.

## Website sign-in (not enabled)

Provider API tokens and website passwords have different trust boundaries. Provider tokens belong in Synapse’s non-synchronizing, device-only Keychain items. Keep website credentials in the user’s Password AutoFill provider instead. Apple Passwords may synchronize if the user enables iCloud Passwords & Keychain; Synapse does not change that setting.

A model may eventually ask the operator to sign in to an explicitly named HTTPS origin. Suspend model observation and actions during the human authentication step. Any supported AutoFill must be system-mediated and bind to that origin; stop if the destination changes or the platform cannot provide that isolation. Never read, copy, capture, or store the password, one-time code, cookies or session token in Synapse, and never include them in screenshots, model input, logs, or history. Passing control of an authenticated browser session back to a model is not part of the initial browser release.
