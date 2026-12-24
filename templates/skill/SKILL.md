---
name: verb-object
description: <Third person. What it does in one clause.> Use when <trigger phrases a user would actually say>. Not for <nearest neighbor case> (use <other-skill>).
metadata:
  layer: platform
  kind: capability
  risk: writes-infra
  requires: []
---

# <Title in sentence case>

## Goal

<One or two sentences: the outcome this skill delivers, and its scope boundary (what it deliberately does not do).>

## When to use

### Use when

- <Situation or request that should trigger this skill>

### Do not use when

- <Nearby situation> — use `<other-skill>` instead.

## Inputs

### From the user

- **<Input>** — <why it is needed; default to suggest, if any>.

### From the repo

- `<path>` — <what is read from it>.

### From upstream skills

- None.

## Prerequisites

- [ ] <State that must be true before Step 1, and the skill or command that establishes it>

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: <verb phrase>
- [ ] Step 2: <verb phrase>
- [ ] Step 3: Validate
```

### Step 1: <Verb phrase>

<Instructions. Name the tool or script to run and whether to execute it or read it.>

### Step 2: <Verb phrase>

<Instructions.>

### Step 3: Validate

<Run the validator. If it fails, fix and return to the failing step. Proceed only when it passes.>

## Outputs

### Files changed

- `<path>` — <what changes; committed or gitignored>.

### Report to the user

- <What the final message must contain: PR link, plan summary with destroys on their own line, open gaps.>

## Verification

- <How to prove the outcome actually exists — a query, CLI call, or output to inspect — not just that a command exited 0.>

## Rules

### Always

- <Required behavior>

### Never

- <Forbidden behavior>

## Known issues

- None.

## References

- None.
