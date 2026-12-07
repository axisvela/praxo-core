# Java Reference Applications

PRAXO-CORE (praxo-core, praxocore) embeds into Spring Boot without replacing
application-owned identity, storage or business effects. Choose a scenario:

| Depth | Scenario | What it demonstrates |
| --- | --- | --- |
| Introductory | [Commerce assistant](commerce-assistant/README.md) | Existing deterministic/live-capable shopping draft slice, fixture catalog and in-memory state |
| Integrated | [Service desk](service-desk/README.md) | Authenticated tenant-bound requests, JDBC drafts, transactional review and audit history |

The original commerce application is retained under `commerce-assistant/`.
Commands must run inside the selected scenario, not this catalog directory.
Historical commerce CI does not establish service-desk acceptance. Neither path
executes payments or real infrastructure actions.
