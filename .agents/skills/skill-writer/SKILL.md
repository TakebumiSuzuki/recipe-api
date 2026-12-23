---
name: skill-writer
description: Write high-quality AI agent skills — author a new skill from scratch or improve how an existing skill is written. Use this whenever the user wants to create a skill, draft or rewrite a SKILL.md, turn a workflow or set of instructions into a reusable skill, or fix a skill that is not being followed reliably (steps get skipped, instructions ignored, too rigid, or too vague). Covers picking the skill type, writing the description so it triggers, structuring with progressive disclosure, and applying concrete prompt-writing techniques (gates, checklists, batch-reads, few-shot examples). Use it even when the user just says "make a skill for X" without mentioning SKILL.md.
---

# Skill Writer

Guide for writing or refining lean, effective `SKILL.md` files that work reliably with
capable modern AI agents.

## Core philosophy

- **Principles over micromanagement.** Modern models have strong judgment — explain *what*
  matters and *why*, and let the model adapt *how* to the situation. Rigid step lists,
  mandatory `N/A` tables, and over-specified output templates make skills brittle and
  cause box-ticking.
- **Reserve hard rules for real failure modes.** Use explicit blocking gates or negative
  rules only where models reliably go wrong: irreversible side effects (e.g. committing,
  pushing, deleting), tempting shortcuts (e.g. skipping UI checks), or strict ordering
  requirements.
- **Lean beats thorough.** Every unnecessary line dilutes the rules that actually matter.
  Don't restate general engineering knowledge the model already has.

## Authoring flow

Adapt to where the user is (skip discovery if they already have a draft or workflow in the
current conversation):

1. **Clarify intent**
   - What capability or outcome should the skill deliver?
   - Should it **auto-trigger** when relevant requests appear, or be **explicit-only**
     (e.g. expensive or opinionated workflows)?
2. **Match structure to skill type**
   - **Workflow** (order & guardrails matter): concise goal + clear non-negotiable gates +
     lightweight flow.
   - **Judgment / policy** (criteria matter, not fixed order): principles + a few concrete
     examples; avoid rigid step lists.
   - **Knowledge / reference** (specs, CLI commands, APIs): clean headings, examples, and
     lookup tables; no workflow ceremony.
3. **Verify exact facts**
   - Never write CLI flags, APIs, config keys, or runtime-specific frontmatter fields from
     memory — confirm them from primary sources or documentation.
4. **Write frontmatter and structure**
   - A skill lives in `<skill-name>/SKILL.md` (lowercase hyphenated folder name matching
     `name`), with optional `scripts/`, `references/`, and `assets/` subdirectories.
   - **`description` controls triggering** — state both *what* it does and *when* to use
     it (use third-person or imperative, not "I" / "you"). Make auto-trigger descriptions
     concrete about user phrasings and edge cases; keep explicit-only descriptions short
     and factual.
   - **Cross-agent compatibility**: stick to standard `name` and `description` frontmatter
     and avoid agent-specific frontmatter fields, preprocessing syntax, or tool names
     unless the skill intentionally targets a single runtime.
   - **Progressive disclosure**: keep `SKILL.md` concise (well under ~500 lines). Split
     large, optional material into `references/` linked directly (one level deep) from
     `SKILL.md`, and add a short TOC to long reference files.
5. **Apply targeted techniques only where needed**
   - **Blocking gate**: `"Do not run X until the user confirms Y"` for risky actions.
   - **Anti-shortcut rule**: `"Do NOT substitute Y for X"` when a faster wrong path exists.
   - **Stop condition**: bound scope or retry loops (`"Do not push"`, `"Stop and report"`).
   - **Few-shot example**: one concrete example beats a paragraph of formatting rules.
   - **Conditional routing**: small condition → action table when behavior branches cleanly.
6. **Review critically**
   - Re-read cold as the executing agent: cut dead weight, verify every `references/` link
     is actually referenced, confirm the `description` matches the intended trigger style,
     and check that hard rules are unmistakable without turning the whole file into ALL
     CAPS.
   - For complex or high-stakes skills, optionally ask a fresh subagent to critique the
     draft using [references/independent-review-prompt.md](references/independent-review-prompt.md),
     then apply only the feedback that genuinely improves clarity or reliability.
