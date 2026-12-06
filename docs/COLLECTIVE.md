# How models work together

Synapse sends text-only model requests using the connections you select. It does not grant models access to tools, files, or shell commands in this version.

## Council with two models

1. The lead drafts an answer to the task.
2. The specialist receives the lead draft as labeled evidence and critiques it against the task.
3. The lead receives the draft and critique and writes the final answer.

The default is three provider requests. Each additional review round adds one lead revision and one specialist critique, up to seven requests total at three rounds. The lead and specialist stay separate even if their display names match. Report strings are untrusted evidence; they cannot add provider instructions or call tools.

If the lead cannot draft, Synapse tries a single independent specialist answer and labels it as such. A failed critique stops further review rounds and the answer notes the missing review. If the lead cannot finish, Synapse shows the most recent usable lead draft and labels it as a draft. Cancellation stops scheduling new work; a provider may still bill for requests already sent.

Other Council team sizes and the Solo, Parallel, and Autonomous modes retain their existing behavior. Selected providers receive the task and any handoffs their phase needs. Sharing past conversation is a separate opt-in. Provider terms and charges still apply.

## Verification

The test suite uses deterministic fake responses at the HTTP transport boundary. It verifies request formats without a real account and makes the specialist and final answer depend on distinct evidence passed from the other model. It also covers bounded additional review rounds, malformed responses, timeouts and cancellation. Live providers and physical-device behavior require separate verification.
