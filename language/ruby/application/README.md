# Ruby Reference Applications

PRAXO-CORE (praxo-core, praxocore) embeds into Rails while the host owns identity,
business state and effects. Choose a scenario:

| Depth | Scenario | What it demonstrates |
| --- | --- | --- |
| Introductory | [Commerce assistant](commerce-assistant/README.md) | Preserved minimal Rails host, catalog/quote/draft tools and in-memory state |
| Integrated | [Service desk](service-desk/README.md) | Rails API, server-bound tenant identity, Active Record/SQLite persistence, review and audit history |

The original commerce implementation and its historical live-model record remain
under `commerce-assistant/`; they are not evidence for the new service desk.
Run commands from the chosen scenario. This directory is only a catalog.
