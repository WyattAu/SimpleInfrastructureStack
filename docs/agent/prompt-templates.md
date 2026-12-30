# Prompt templates with DONE criteria

Every task prompt should state its finished artifact. Copy the closest
template, fill the brackets, delete what does not apply.

## Migration window

```text
Move <stack> from <old host> to <new host>.
DONE = <app> answers <public URL> with <expected code> AND the old copy is
stopped (not removed) AND the ledger row is updated with evidence.
Constraints: no data loss, rollback = restart the old stack.
```text

## Incident

```text
<service> is down/erroring (<symptom>).
DONE = root cause named in the log or by experiment AND the service serves
again AND a prevention item exists (watchdog/rule/record).
Do not restart blindly: capture state first (docker ps -a, logs, dmesg).
```text

## Audit / review

```text
Audit <target> against <standard>.
DONE = findings table (severity, evidence file:line) + the 3 highest-value
fixes applied or filed as issues.
```text

## Build / port

```text
Implement <feature> in <repo>.
DONE = `cargo test -p <crate>` green AND <binary/screen> shows <behavior>
AND committed on a branch with a message naming the verified evidence.
Respect the offload rule: >5 min builds go to hosting01 (offload-build.sh).
```text

## Data move

```text
Copy <dataset> from <src> to <dst>.
DONE = sizes match (du -s) AND a sample file checksums equal AND the app
opens its data on dst AND src is untouched for <N> days.
Use rsync (resumable), never one long tar stream on HDD.
```text

## Rules that apply to every template

- One DONE criterion per task; if there are two, the second is another task.
- Evidence is a pointer (URL code, test name, commit), never a transcript.
- Destructive steps list their rollback line.
- Long-running steps are detached with a log path named in the prompt.
