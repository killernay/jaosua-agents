# jaosua-agents

Multi-agent **"เจ้าสัว / Tycoon"** orchestration system — a tmux-based hierarchy of AI agents
(CEO → Manager → Advisor → Staff×7) commanded by one human boss ("เทพ").

A 100% rewrite of `multi-agent-shogun`: reverse-engineered from the working code,
re-themed corporate-Thai, theme-decoupled, portable (macOS + Linux), bilingual EN/TH.

## Status
Design phase. Start here:

- **[PRD.md](PRD.md)** — product requirements, target architecture, phased build plan.
- **[docs/reference/](docs/reference/)** — reverse-engineered specs of the reference system
  (delivery engine, startup/topology, CLI adapter, data model, persona/theme).

## Language
Code + docs in English. Persona/display bilingual EN/TH via a single `locale: en|th` switch.
