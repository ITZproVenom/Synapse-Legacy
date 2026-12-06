# How models work together

Synapse uses the model connections you select. Runs are text-only by default. In Solo with the official Anthropic connection, **Sending details** can enable one local integer calculation for the current task. The result goes to Anthropic in at most one extra request, which may incur provider charges. This permission resets after sending or changing models or mode. There is no model access to files or shell commands.

## Council with two models

1. The lead drafts an answer to the task.
2. The specialist receives the lead draft as labeled evidence and critiques it against the task.
3. The lead receives the draft and critique and writes the final answer.

The default is three provider requests. Each additional review round adds one lead revision and one specialist critique, up to seven requests total at three rounds. The lead and specialist stay separate even if their display names match. Report strings are untrusted evidence; they cannot add provider instructions or call tools.

If the lead cannot draft, Synapse tries a single independent specialist answer and labels it as such. A failed critique stops further review rounds and the answer notes the missing review. If the lead cannot finish, Synapse shows the most recent usable lead draft and labels it as a draft. Cancellation stops scheduling new work; a provider may still bill for requests already sent.

## Council with three to six models

Specialists research independently. In review, each gets the other specialists’ reports as peer evidence and sees its own previous work separately. Every report carries a stable seat label in selection order, so the lead can distinguish models even when their display names match. Failed reports keep their seat label without sharing provider error details. The number of requests is unchanged.

In every mode, selected providers receive the task and any handoffs their phase needs. Sharing past conversation is a separate opt-in. Provider terms and charges still apply.

## Verification

The test suite uses deterministic fake responses at the HTTP transport boundary. It verifies request formats without a real account and makes the specialist and final answer depend on distinct evidence passed from the other model. It also covers bounded additional review rounds, malformed responses, timeouts and cancellation. Live providers and physical-device behavior require separate verification.
