# Compare PR publications during a cutover

Compare the existing and candidate publications at the same cutoff. Use the same repository and inclusive lower merge clock in each export. Run the query with a read-only Plow credential. It uses the published PR samples and adheres to their retention window. Keep both exports and the report private.

```bash
psql -XAt -v ON_ERROR_STOP=1 -v repository=owner/repo -v since_ms=START_MS \
  -f transform/overview/cutover/snapshot.sql > baseline.json
```

Run the same query against the isolated candidate with its own connection settings and write `candidate.json`. Run the comparator from the Plow checkout.

```bash
node transform/overview/cutover/compare.ts baseline.json candidate.json > comparison.json
```

The report includes the union of repository and PR number pairs, the merge clock and SHA on both sides, the original thread keys, and changes to timing and spend fields. A numeric zero and an unavailable metric remain distinct. A missing merge clock or SHA leaves the merge unverified. Missing PRs, differing merges, duplicate keys, and partial publication flags need review. A status of `compared` means the rows could be compared.

For a changed owner, follow the original T3 link to its retained run and the candidate link to its exact scoped Codex creation receipt. Confirm the same native thread with the retained session binding when one exists. Compare the changes to the first run, human waits, phase times, estimated spend, and priced request counts on that PR. Review the saved Thread Details and Viewer readouts separately. Equal totals can hide a change on an individual PR.
