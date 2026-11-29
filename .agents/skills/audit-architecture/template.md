---
date: YYYY-MM-DDTHH:MM:SSZ
agent: "[Agent]"
model: "[Model]"
git_commit: "[short hash]"
branch: "[branch]"
repository: "forka"
health_score: "[0-100]/100"
status: "[Healthy | Needs Attention | Critical Violations]"
tags: [architecture, boundaries, techdebt, xref, elixir, phoenix]
---

# Architecture, Boundaries & Tech Debt Audit

- **Date:** `YYYY-MM-DD`
- **Time:** `HH:MM:SS TZ`
- **Agent:** `[Agent]`
- **Model:** `[Model]`
- **Git Commit:** `[short hash]`
- **Branch:** `[branch]`
- **Context Health Score:** **`[XX/100] ([Healthy | Needs Attention | Critical Violations])`**

---

## 1. Score

| # | Metric | Score | Notes |
| :--- | :--- | :--- | :--- |
| 1 | Boundary violations | `XX/25` | |
| 2 | Cycles | `XX/20` | |
| 3 | Context size & cohesion | `XX/15` | |
| 4 | Coupling | `XX/15` | |
| 5 | Duplication & static analysis | `XX/15` | |
| 6 | Domain contracts (`mix doctor`) | `XX/10` | |
| | **Total** | **`XX/100`** | |

## 2. Context Matrix

| Context | Level | Modules | Public functions | Depends on (declared) | Calls (actual) | Called by | Violations |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `Forka.<Context>` | 1–4 | X | Y | `A`, `B` | `A`, `B` | `C` | 0 |

## 3. Boundary Findings
- [ ] **[ARCH-01]** `file.ex:line` — `blocker | warning` Title: violation, then remediation (before / after). *(or "None.")*

## 4. Tech Debt Findings
- [ ] **[DEBT-01]** `file.ex:line` — `effort: low | medium | high` Title: what is duplicated or complex, and what to extract. *(or "None.")*

## 5. Command Output Summary
- `mix xref graph --format cycles --label compile-connected`: [result]
- Context call graph: [cycles, undeclared dependencies]
- Web-layer persistence grep: [result]
- Cross-context foreign keys: [count, any without `on_delete: :restrict`]
- `mix credo --strict`: [result]
- `mix doctor`: [result]

## 6. Prioritized Actions
1. [Highest priority]
2. [Next]
