<!--
Keep the description in English and reviewer-facing: Summary + Changes + Validation.
Assignees, labels and milestones come from actual PR metadata, never from checkboxes.
The External provider acknowledgement is required because tooling cannot infer that a
new named provider was authorized.
-->

## Summary
<!-- 1-2 sentences on what changed and why. Do not list file names here. -->

## Changes
<!-- Short reviewer-relevant bullets about behavior and contracts, not a commit ledger. -->
- Describe the change.

## Validation
<!-- The build, test, or manual verification you actually performed. -->
- Describe the build, test, or manual verification performed.

## Review Checklist
<!--
The agent's own checks, done before opening the PR. They are not prompts for the reviewer.
Do each check, then tick it and say on its line what you checked or found ("no impact" counts).
Leave an item unticked only if the check was not done, and give the reason on its line.
-->
- [ ] **Behavior**: reviewed intentional behavior changes and unintended side effects.
- [ ] **Regression**: assessed affected paths and recorded the relevant evidence above.
- [ ] **Compatibility**: reviewed compatibility and migration impact, if applicable.
- [ ] **Security**: assessed security implications, if applicable.
- [ ] **Documentation**: updated relevant docs or confirmed no change is required.
- [ ] **External provider**: no new named provider is introduced, or any new provider was explicitly selected by the user before implementation (required acknowledgement).
