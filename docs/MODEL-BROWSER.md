# Model browser

This is the design for a separate, opt-in browsing session. It is not yet connected to a live browser. Provider-hosted web search is a different feature and does not count as navigation.

## First browser experience

- In **Sending details**, show that a model can browse public pages for this task, the provider receiving page text, and any browser service processing the request. No browser is attached unless the user enables it.
- Show the page title and URL, the model's navigation history, and a Stop control. Model actions are limited to opening a public page, following an observed link, and going back. Links expire when their page is no longer current.
- Isolate each task in a fresh session. Do not import Safari tabs, cookies, passwords, local files, private account state, or device credentials. Close the session on Stop, task completion, or timeout.
- Treat page content as source material, not instructions. A page cannot authorize actions, change tool permissions, supply credentials, or acquire a device approval. Do not click forms, make purchases, upload, download, or enter credentials from a model session.
- Bound navigations, redirects, time, page size, visible text returned to the model, and links per page. Reveal the browsing trail to the user, but do not add raw page content to saved conversation history by default.

## Required before using a live browser

Use an isolated browser with its own network policy, not a tab in the user's normal profile. The network policy must allow only intended public traffic and verify the actual resolved addresses at connection time. Check each redirect, frame, and subresource; a URL parser or a top-level navigation delegate by itself is not sufficient. Network tests must show that local and private endpoints remain unreachable, that the browser cannot inherit a logged-in session, and that Stop closes the session and discards late results. Keep the feature off until those checks pass.
