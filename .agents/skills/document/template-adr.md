---
adr: "ADR-NNN"
title: "[Short noun-phrase title]"
status: "Accepted" # Proposed | Accepted | Deprecated | Superseded by ADR-XXX
date: YYYY-MM-DDTHH:MM:SSZ
agent: "[Agent]"
model: "[Model]"
git_commit: "[short hash]"
branch: "[branch]"
repository: "forka"
spec_ref: "[docs/specs/... if applicable]"
research_ref: "[docs/researches/... if applicable]"
tags: [adr, architecture, elixir, phoenix, relevant-context-names]
---

# ADR-NNN: [Short noun-phrase title]

- **Date:** `YYYY-MM-DD`
- **Time:** `HH:MM:SS TZ`
- **Status:** `Accepted` *(or `Proposed` / `Deprecated` / `Superseded by ADR-XXX`)*
- **Agent:** `[Agent]`
- **Model:** `[Model]`
- **Git Commit:** `[short hash]`
- **Branch:** `[branch]`
- **Related Spec / Research:** `[docs/specs/... | docs/researches/...]`

---

## 1. Context and Problem
[2–4 sentences: the domain, OTP, or Phoenix forces at play and the decision that had to be made.]

## 2. Decision Drivers
- **[Driver]:** [e.g. Context isolation (AGENTS.md §2)]
- **[Driver]:** [e.g. low-latency LLM streaming over LiveView]

## 3. Options Considered
1. **[Option 1]**
2. **[Option 2]**
3. **[Option 3]** *(if any)*

## 4. Decision
**Chosen: [Option X]**, because [justification grounded in Elixir/Phoenix architecture and project goals].

### 4.1 Positive Consequences
- [Benefit]

### 4.2 Negative Consequences & Mitigations
- **Trade-off:** [Cost or complexity]
- **Mitigation:** [How code or tests contain it]

## 5. Pros and Cons of Each Option

### [Option 1]
[How it works]
- **Good**, because [...]
- **Bad**, because [...]

### [Option 2]
[How it works]
- **Good**, because [...]
- **Bad**, because [...]

## 6. References
- **Modules / schemas:** `[lib/forka/...]`
- **Specification:** `[docs/specs/...]`
- **Research:** `[docs/researches/...]`
