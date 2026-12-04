---
name: human-friendly
description: 'Use when the user asks for plain language, human-friendly, scannable or easier-to-read text, or to rewrite prose for people. Not for controlled English (asd-ste100).'
disable-model-invocation: true
---

# Human-friendly writing

Write clear text that readers can scan quickly.

## Rules

1. Start with the answer or next step.
2. Use common words, active voice, and short sentences.
3. Keep paragraphs to one to three sentences.
4. Use lists only for steps or options.
5. Remove filler, repetition, and jargon. Define terms that must stay.
6. Sound direct and calm.
7. Avoid em dashes, semicolons, decoration, and canned openings.
8. Keep exact commands, URLs, paths, API names, numbers, and required syntax.

## Scope

Use this skill for chat, docs, specs, tickets, PR descriptions, comments, code comments, identifiers, and user-facing text when practical.

Do not flatten creative or marketing text when voice and persuasion matter.

## STE100 handoff

Use `asd-ste100` for ambiguous agent-facing or technical instructions, tool descriptions, error messages, prompts, runbooks, and status text. It flags rule violations and preserves facts, conditions, and scope.

Do not force an STE rewrite onto creative or persuasive text. The skill is inspired by ASD-STE100 and does not replace official standard validation.

## Self-check

- The main point is in the first one or two lines.
- No paragraph is too long.
- No filler or repeated conclusion remains.
- Technical facts and required syntax are preserved.
- The style fits the audience and purpose.
