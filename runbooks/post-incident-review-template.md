# Post-incident review: <short title>

> Blameless: focus on how the system and process allowed this, not on who made a mistake.

| | |
|---|---|
| **Date** | YYYY-MM-DD |
| **Severity** | critical / warning |
| **Duration** | detected → resolved (minutes) |
| **Services affected** | |
| **Error budget spent** | % of the 30-day budget |
| **Author / reviewers** | |

## Summary

Two or three sentences: what happened, who was affected, how it was fixed.

## Timeline (local time)

| Time | Event |
|---|---|
| hh:mm | Change deployed / trigger |
| hh:mm | Alert fired (which one) |
| hh:mm | Acknowledged by on-call |
| hh:mm | Mitigation applied (e.g. rollback) |
| hh:mm | Service healthy, alert resolved |

## Impact

What users saw (errors, latency, data), how many, for how long.

## Root cause

What actually caused it. Ask "why?" until you reach something the team can change.

## Detection

- How was it detected: alert, user report, or chance?
- Could it have been detected sooner?

## What went well

-

## What went badly / where we got lucky

-

## Action items

| Action | Type (prevent / detect / mitigate) | Owner | Ticket | Due |
|---|---|---|---|---|
| | | | | |
