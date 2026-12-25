<!--
Delete this comment in the finished document.
- Write to the exact OUTPUT_FILE path you were given. The name is <project>-<module-slug>_기여_후보.md,
  or ..._기여_후보_B.md for the second finder.
- One file per module. Repeat the "기여 후보 #N" section for each candidate.
- Write in the language of the user, but keep the Korean headings and labels below exactly as they are.
  Later steps and existing run documents use them.
- Fill in code locations, current code and comparisons from the real source. No blanks, no guesses.
- Do not quote issues or comments. If you must, put the source URL on the same line or the next one.
-->

# <project>-<module-slug> 기여 후보 분석

<!-- Candidates that were analyzed and rejected. Delete this section if there are none. -->
## 제외된 후보: <one-line description>

1. **<reason>**: <evidence>

---

## 기여 후보 #1

<!-- typo-fix means that behavior does not change. It has no test and no issue. -->
**후보 유형**: <wrong-output | logic-error | github-backed | dead-ref-docs | api-contract | npe-guard-fallback | typo-fix>
**spec 게이트**: <exempt:bug-fix|internal|docs|parity | gated:<type>> — <reason>
**고감도 영향**: <yes — which of sensitive_areas and why | no>
<!-- latent-only (no caller reaches it) and unconfirmed (no path found) limit the impact score to 2, whatever the type is. -->
**도달 경로**: <product-reachable | api-contract | latent-only | unconfirmed> — <callers you traced, in one line>
**변경 모듈**: <module address>
**PR 제목**: <title that follows pr_title_style>

### Summary

<which class or method is wrong and what happens as a result, in one sentence>

### Effect after merge

<who will see what differently>

### Evidence

- **Code location**: `<Class>.<method>()` (`<relative path>` line <N>)
- **Proof**:
  - <fact confirmed in the code>
  - <fact confirmed in the code>
- **Comparison**: `<sibling implementation or method in the same repository>` (line <N>) — <why it is right>
- **History**: <what the git history says about the difference: mistake or choice>
- **GitHub**: <title and link of an issue or an incomplete fix. No quotes from the body>

### Current code

```
<the code as it is, with the faulty line marked>
```

### Proposed change

```
<one snippet that follows the syntax limit and comments policy of the project>
```

### Proof for npe-guard-fallback

<!-- Required for npe-guard-fallback. Delete this section for other types. -->
- **realistic-trigger**: <code path on which null or blank arrives in normal use>
- **exhausted-higher**: <what you searched for in prefer_classes without finding anything>

### Review value

- **Why it would be merged**: <clear defect, real scenario, consistency with existing code or docs>
- **Test plan**: <test class and cases, or "no test: behavior does not change" for typo-fix>
- **Extra artifact**: <needed or not, and which section>
- **Risk**: <contact with sensitive areas or contracts, and why it is acceptable>

<!-- Keep this format. Scores are 0-5 each and the total is always out of 25. -->
점수: 명확성 <N> / 영향 <N> / 머지용이성 <N> / 테스트가능성 <N> / 리스크낮음 <N> = <total>/25
