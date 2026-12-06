# Run Plow after five merged pull requests

The hourly PR cycle publication already reads and reconciles GitHub merge
evidence. The trigger consumes its complete merge samples after publication.
This keeps merge identity and timing aligned with Plow's evidence and uses the
existing collector and worker. Each configured repository accumulates its
own five distinct merges. The batch queues a T3 task only when the
repository's published Plant score is below 50% with data quality above 75% and complete source reads.

The trigger uses the dashboard's default comparison of the latest ten
merges against the preceding fifty. Complete merge, thread, and usage
reads are required. A missing score, partial read, data quality at or below
75%, or a score at or above 50% skips the batch. Skipped
batches consume their five merges, so a later score only governs later batches.

## Enable on Clanker

1. For each repository collected by Plow, create an **On webhook** scheduled
   task in its T3 project. Set it to continue in the same thread. An unbound
   task in continue mode binds to the thread it starts on its first run.
   Set the prompt to run `$plow` for the exact repository. Include
   `{{body.pullRequests}}` and `{{body.batchId}}` as batch context. Filter
   `body.repository` to that repository and require `body.batchId`. Set the
   **Replay key** to `{{body.batchId}}`.
2. The normal Time and Tokens rollout mounts the private
   `$PLOW_LGTM_WORKDIR/merge-trigger` directory. Atomically install an
   owner-readable `target.json` there containing an array of targets, one
   per repository. The original single-target object format remains valid.

   | Field | Value |
   | --- | --- |
   | `repository` | Lowercase GitHub owner and repository, such as `tryapparent/plow` |
   | `enabledAtMs` | Activation time in UTC Unix milliseconds. Preserve it when rotating credentials. |
   | `url` | The HTTPS URL issued by T3 for the task. Treat the whole URL as a credential. |

3. Enable the T3 webhook tasks and pause any hourly agent task they replace.
   Inspect the next scheduled PR publication and its `PlowMergeTrigger`
   invocation for each repository.
   At the fifth observed merge with a qualifying score, check `PlowMergeBatch` and the T3 delivery
   and run records. A T3 Connect receipt confirms admission. The run record
   confirms that the agent started.

Other production installs can attach [the Compose override](merge-trigger.compose.yaml)
to the existing worker. Set `PLOW_ETL_MERGE_TRIGGER_DIR` to the private
configuration directory and make it readable by the worker's UID. Removing
the configuration file pauses new admissions. Pause the T3 task to prevent
pending deliveries from starting a run during a hold.

## Coverage and replay

The activation time excludes historical merges. A Restate object per
repository and activation remembers PR identities in the rolling publication
window and carries the unused remainder into the next publication. Late
arrivals inside that window can fill a subsequent batch. Manual cycle
publications and partial merge publications do not advance the count.
A coverage gap beyond the rolling window fails visibly for operator review.

Restate durably schedules a delivery for each group of five. Both systems
use a stable batch ID so retrying the same delivery does not consume another
batch. Delivery retries stop after one day, inside T3's seven-day replay
key retention on the verified server version. Inspect the matching T3
delivery before recovering an expired batch. Keep the same activation time
and task for credential rotation so the counter and replay keys stay intact.

Run `bash platform/enablement/verify.sh --etl` for an isolated
Loki, Restate, worker and HTTPS webhook proof.

## Native Codex cutover requirements

Keep Restate's activation clocks, merge counts, score gate, remainders and
batch identity when replacing the dispatch destination. Give each repository a
continuing native thread and serialize submissions to that thread.

In an isolated Codex App Server 0.172.0 with a loopback model fixture, two
`turn/start` calls with the same `clientUserMessageId` started two distinct
turns. The rollout retained the supplied ID on each `item_completed`
`UserMessage` with its exact thread and turn. Use the ID for reconciliation
and give the dispatch adapter a durable admission record per existing batch
ID. Recover a lost RPC response from the matching owned rollout item and its
turn outcome. Keep ambiguous submissions unresolved and visible.
[Codex App Server protocol](https://learn.chatgpt.com/docs/app-server)

Before switching the configured destination, verify admission, start,
completion, replay and response-loss recovery for both repositories. Use a
single active destination per repository during the switch. Preserve the
existing activation and Restate journal so a credential or destination
change keeps the batch counter and replay history.

The native candidate accepts a `codex` destination in place of `url`. Its fields
are `socket`, `scope` and `sessionId`. Configure a dedicated continuing Codex
thread for each repository. The socket path is inside the worker, usually under
`/run/plow-codex` when using [the native mount override](native-merge/compose.yaml).
The rollout collector must use the same scope and read from the same App Server
installation. If the configured App Server path is a symlink, mount the
parent directory of the resolved socket and configure the socket's filename
under `/run/plow-codex`. The override mounts a private durable state directory writable by
the worker UID. Keep that directory with the Restate journal during upgrades and
rollback. An admitted batch with an unresolved response retains its send claim.
The worker reconciles the known thread and batch against the owned rollout
before reporting completion. The private Restate handler
`PlowMergeBatch/<batch-id>/receipt` exposes a terminal receipt and its exact
Codex turn and source event IDs. Resolve outstanding legacy deliveries before
changing their configured destination. Each batch keeps the transport selected
at admission, and historical batch journals use their webhook transport.
