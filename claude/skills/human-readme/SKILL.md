---
name: human-readme
description: Rewrite and refactor documentation (README, guides, docs) for human readability using plain language, a two-sentence overview, working quick-start commands, tables, and short sections. Use when the user asks to rewrite, improve, simplify, or review a README or docs.
---

# Human-Readable Documentation

Rewrite documentation so a busy human understands what it is and how to use it within a minute.

## Principles

- Lead with two sentences: what this is and why it matters. Then the "how".
- Put **Quick Start** near the top with copy-pasteable commands that actually work.
- Use short sentences, active voice, and plain words; explain jargon on first use.
- Prefer headings, bullet lists, and tables over long paragraphs.
- Show minimal, realistic examples; no placeholder walls of text.
- Cut fluff, repetition, and filler words ("simply", "just", "obviously", "in order to").
- Keep every command, path, link, and option accurate: verify against the repository before writing it.

## Workflow

1. Read the current document and every file it references (scripts, configs, Makefile, CI).
2. Identify the audience and the top 3 tasks they need to accomplish.
3. Draft in this order: title, two-sentence overview, Quick Start, main usage/config sections, troubleshooting or FAQ if useful.
4. Tighten: delete anything that does not help the reader do a task.
5. Run the repository's Markdown linter or link checker if one is configured.

## Checklist

- [ ] Overview is at most two sentences.
- [ ] Quick Start commands were verified against the code.
- [ ] Each section has a clear heading; nesting stays at three levels or fewer.
- [ ] No dead links, stale paths, or unverified commands.
- [ ] Nothing is repeated in two places.
