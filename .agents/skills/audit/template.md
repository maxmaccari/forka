---
date: YYYY-MM-DDTHH:MM:SSZ
agent: "[Agent]"
model: "[Model]"
git_commit: "[short hash]"
branch: "[branch]"
repository: "forka"
mode: "[full | quick | focus:<area> | since:<ref>]"
overall_score: "[XX/100]"
grade: "[A | B | C | D | F]"
status: "[Excellent | Good | Needs Attention | Needs Work | Critical | CRITICAL (override)]"
tags: [audit, project-health, elixir, phoenix]
---

# Forka Project Health Audit

- **Date:** `YYYY-MM-DD`
- **Time:** `HH:MM:SS TZ`
- **Agent:** `[Agent]`
- **Model:** `[Model]`
- **Git Commit:** `[short hash]`
- **Branch:** `[branch]`
- **Mode:** `[full | quick | focus:<area> | since:<ref>]`
- **Overall:** **`[XX/100] (Grade [A–F] — [Status])`**

---

## 1. Summary & Scorecard

[2–3 sentences: overall health, strengths, top risks.]

| Pillar | Weight | Score | Grade | Key takeaway |
| :--- | :--- | :--- | :--- | :--- |
| **1. Architecture & boundaries** (`audit-architecture`) | 20% | `XX/100` | | |
| **2. Ecto, LiveView & OTP performance** | 25% | `XX/100` | | |
| **3. Security & authorization** | 25% | `XX/100` | | |
| **4. Test health** | 15% | `XX/100` | | |
| **5. Dependencies & toolchain** | 15% | `XX/100` | | |
| **Overall** | **100%** | **`XX/100`** | | |

**Critical override triggered:** `[No | Yes — reason]`
**Checks skipped:** `[e.g. Dialyzer in --quick mode, or "None"]`

## 2. Critical Issues
- [ ] **[AUD-01]** `[Pillar]` `file.ex:line` — Title: explanation and fix. *(or "None.")*

## 3. Warnings by Pillar
### 3.1 Architecture & boundaries
- [Findings, or "Clean — 0 violations, 0 cycles."]
### 3.2 Performance
- [Findings or "Clean."]
### 3.3 Security
- [Findings or "Clean."]
### 3.4 Test health
- [Findings or "Clean."]
### 3.5 Dependencies & toolchain
- [Findings or "Clean."]

## 4. Prioritized Actions
- **Immediate (blockers, security, failing checks):**
  1. [Item]
- **Short term (before next release):**
  1. [Item]
- **Long term:**
  1. [Item]
