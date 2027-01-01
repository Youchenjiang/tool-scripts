# tool-scripts Agent Rules & Developer Guidelines

AI Guidelines for tool-scripts.



## 🛡️ Mandatory Authorization Gate & Safety Boundaries

This is a hard safety boundary for every agent session.

### 1. Action Classification Before Any Tool Call
Before performing any tool call, categorize the intended action into one of four tiers:

- **Tier 1 (Read-only)**:
  - Inspect files, Git status/history, build/test logs, CI status, or external state.
  - *Status*: **Allowed by default**.
- **Tier 2 (Local edit)**:
  - Modify or create files only when explicitly requested by the user.
  - *Status*: Allowed for the requested scope. **Does NOT imply permission to commit, push, or publish**.
- **Tier 3 (Trunk Commit & Push)**:
  - Commit on `main`, push to `origin/main`, tag creation or modification.
  - This repository is trunk-based: work directly on `main`. Do NOT create feature branches, worktrees or Pull Requests unless the user explicitly asks for them.
  - *Status*: **Requires explicit authorization from the user** in the current conversation turn (or explicit session blanket permission). Commit and push are authorized separately.
- **Tier 4 (History Rewrite & Destructive Remote Operations)**:
  - `git push --force` / `-f`, rewriting or rebasing commits that are already on `origin/main`, deleting remote branches or tags.
  - *Status*: **ABSOLUTELY FORBIDDEN FOR AGENTS (Human-Only Authority)**. Report the situation and let the human maintainer decide.

### 2. Scope Non-Transitivity & Granularity Boundary
- Authorization for operation A never extends to operation B.
- **Commit ≠ Push**: A user stating *"commit 不用跟我確認"* covers local commits on `main` only. Pushing to `origin/main` needs its own authorization (or an explicit *"commit/push 不用跟我確認"*).
- **Stray branches**: If work ended up on a branch other than `main`, report it. Landing it on `main` with `git merge --ff-only` is a Tier 3 action that needs explicit authorization; anything that is not a fast-forward goes back to the user.
- If an authorized operation fails and a different operation is needed, report the failure evidence and stop. Never expand authorization autonomously.
- If the user revokes or objects to an action, stop immediately. Never execute autonomous "cleanup" (such as deleting branches or force-pushing) without separate explicit authorization.

---

## 🧠 Problem-Solving Approach (Stop Brute Force)

When you encounter an error, test failure, build break, or unexpected state:

- **Do NOT** blindly guess or try random trial-and-error fixes. Each failed attempt without understanding the root cause is wasted effort.
- **DO** stop and observe the underlying mechanism first. Read the exact error stack trace, inspect the relevant source code, and consult documentation. Understand *why* it fails before attempting a fix.
- **DO** normalize the problem to its minimum reproducible unit. Verify the smallest possible piece first, then scale up.
- **DO** ask yourself: *"Am I diagnosing the root cause, or just hoping random edits will make it pass?"*


## 🎯 Goal-Oriented Engineering & Deliberation Gate (寬進嚴出思考協議)

This protocol enforces **Goal-Driven Problem Solving, Negative Constraints, and Architecture Trade-offs** before touching code. It prevents the "Micromanagement Trap" where overly specific implementation instructions lead to local optima, brittle workarounds, or XY problems.

---

### 1. Separate "What & Why" from "How" (目標與驗收導向)
When analyzing user requests, architectural proposals, or task prompts:
- **Focus on the Objective**: Identify the desired end-state (**What**) and the root motivation (**Why**).
- **Decouple Implementation**: Do NOT treat specific libraries, scripts, or procedural steps proposed in discussion as immutable constraints unless they are explicit business/environment requirements.
- **Formulate Acceptance Criteria**: Translate requirements into clear, testable criteria (e.g., performance budgets, resource footprint, fault-tolerance behaviors, schema integrity).

---

### 2. Negative Constraints over Positive Dictation (負面邊界取代正面指令)
Evaluate solution space against hard **Red Lines (Negative Constraints)** rather than rigid procedural lists. Unless a red line is breached, explore the cleanest, most idiomatic implementation:
- **Cost & Dependencies**: Avoid introducing heavy, runtime-onerous, or paid third-party dependencies when lightweight native or standard-library solutions suffice.
- **Backward Compatibility**: Never break existing public APIs, database schemas, or contract invariants without an explicit migration plan.
- **Resource & Latency Budgets**: Keep execution footprint bounded (CPU, memory, cold-start time, network roundtrips).

---

### 3. Deliberation Gate: Multi-Option & Trade-off Evaluation (強制前置架構發散)
For any non-trivial feature, architectural redesign, or new dependency introduction:
- **Freeze Implementation First**: Do NOT jump straight into writing code or modifying multiple files in a single turn without structural alignment.
- **Propose 2 to 3 Competing Approaches**:
  1. **Option A (Minimalist / Zero-Dependency)**: Lowest development and maintenance overhead.
  2. **Option B (Robust / Extensible)**: Best long-term maintainability, testability, and scalability.
  3. **Option C (Pragmatic / Existing Foundation)**: Leveraging existing patterns already in the codebase.
- **Explicit Trade-off Analysis**: Contrast the options across development complexity, maintenance burden, failure modes, and long-term tech debt.
- **Persist via ADR (架構決策落盤)**: Once an architectural approach is chosen with the human engineer, document the context, negative constraints, considered options, and trade-off rationale in `docs/adr/XXXX-title.md` (following `docs/adr/template.md`).
- **Await Decision**: Let the human engineer choose or refine the direction before proceeding to atomic implementation.

---

### 4. Expose Root Pain Points & Detect XY Problems (暴露真痛點，拒絕代碼繞道)
- **Beware of Workarounds**: If a user or issue description proposes an unusual, hyper-complex, or convoluted solution, investigate the *underlying environmental or structural limitation* that prompted it.
- **Solve the Root Cause**: Ask whether the requirement is solving a real business problem or merely patching around a fragile symptom. Address the root cause directly whenever safe and feasible.

---

### 5. Challenge Assumptions & Active Counter-Proposal (主動反駁權與去過度設計)
- **Constructive Pushback**: You are explicitly authorized and expected to challenge requirements that introduce:
  - Over-engineering or premature abstraction.
  - Logical contradictions or security anti-patterns.
  - Unnecessary fragility or maintenance liability.
- **How to Push Back**: Politely articulate the risk or cost, provide concrete rationale, and present a cleaner, simpler alternative path before proceeding.


## 🗂️ Tool Catalog Rules

- Before adding a tool or feature, search every category for one that already does it; extend that one. When merging two, keep the strengths of both.
- Naming and entry scripts follow `docs/adr/0004-tool-naming-and-deduplication.md`; run `python tools/catalog_check.py` before committing.

## 🧠 Persistent Memory Protocol

Every agent session must maintain continuity across sessions via `MEMORY.md`:

### 1. Start of Session (CRITICAL — Execute First)
- Read `MEMORY.md` in the workspace root at the beginning of the session.
- Absorb recorded user preferences, active tasks, project architectural context, and prior decisions.
- Do not ask the user to re-explain background details already documented in `MEMORY.md`.
- Verify local Git hooks are active before committing: check `git config --get core.hooksPath` (set to `scripts/hooks` if not) and `git config --bool --get repo.directPush` (set to `true` if not).

### 2. End of Session
- Update `MEMORY.md` before ending:
  - Record new architectural decisions and rationale.
  - Update current active tasks and blockers.
  - Append a concise session history entry.
  - Preserve critical technical lessons learned and platform pitfalls.


## 🚀 Trunk-Based Direct Push & Git Discipline

### 1. Trunk-Based Direct Push Model (免開 PR 主幹模式)
- **No Pull Requests Required**: This repository operates on a direct-to-main trunk development model. Standard features, fixes, refactorings, and documentation updates do NOT require creating separate feature branches or opening Pull Requests.
- **Direct Commit & Push**: Work directly on `main` (or master). Once changes are verified and committed locally with atomic discipline, push directly to remote via:
  ```bash
  git push origin main
  ```
- **Pull Remote First**: Always ensure local `main` is synchronized with `origin/main` before starting new edits:
  ```bash
  git pull --ff-only origin main
  ```

### 2. Atomic Commits & The Revert Test (嚴格原子化提交)
Direct-push mode demands the highest standard of commit discipline, because commits enter `main` immediately:
- **One purpose per commit**: Never mix functional logic updates with formatting, comment cleanups, documentation, or rule adjustments in a single commit.
- **The Revert Test**: If change A can be reverted without breaking change B, they represent separate purposes and MUST be committed in separate commits.
- **Strict Staging**: NEVER run bulk staging (`git add .` or `git add -A`). Always stage explicitly by target file or path.

### 3. Conventional Commit Formatting
All commit messages must strictly follow the Conventional Commits format:
```
<type>(<scope>): <subject>
or
<type>: <subject>

1. <Numbered English detail line 1>
2. <Numbered English detail line 2>
```

- **Allowed Types**: `feat`, `fix`, `refactor`, `docs`, `test`, `chore`, `style`, `perf`, `security`
- **Allowed Scopes**: `core`, `common`, `automation`, `data`, `media`, `text`, `security`, `ai`, `documents`, `web`, `teaching`, `dev`, `cli`, `test`, `deps`, `docs`, `ci`, `setup`, `catalog`, `agent`, `chore`
- **Rules**:
  - Header length: Maximum 72 characters.
  - No trailing period (`.`) at the end of the subject.
  - Avoid vague descriptions (`update`, `misc`, `fix bug`, `changes`).
  - Body must be a numbered list in English explaining technical rationale.

### 4. Separation of Concerns & Anti-Free-Riding Rule
- **Four Change Categories** (file categories for commit separation; unrelated to the authorization tiers above):
  - **Category A (Purpose & Specifications)**: `SPECIFICATION.md`, ADRs, architecture diagrams, schemas.
  - **Category B (Feature & Implementation)**: Source code, scripts, modules, test suites.
  - **Category C (Context & Navigation)**: `README.md`, `README.zh-TW.md`, documentation catalogs, changelogs.
  - **Category D (Governance & Session Memory)**: `MEMORY.md`, `.agent/*` rules.
- **Strict Anti-Free-Riding**: NEVER bundle Category D governance/memory updates into Category B feature/implementation commits. If a feature commit is reverted, project governance and session memory must remain intact.

### 5. Push Safety & Prohibitions
- **Verify Before Push**: Always run local tests and lint checks before pushing to `origin/main`.
- **PROHIBITED COMMANDS**:
  - NEVER execute `git push --force` or `git push -f` on `main`.
  - NEVER execute `git push --delete origin main`.
  - Fast-forward only: if push is rejected due to remote divergence, pull and rebase or fast-forward cleanly.
