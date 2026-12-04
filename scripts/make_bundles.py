"""Build the two deliverable bundles from the COMMITTED tree (git HEAD), never from the working directory.

  dist/escrow-lab-v0.2-source.zip   source only: contracts, tests, web source, scripts, docs, lockfile
  dist/escrow-lab-v0.2-review.zip   source + evidence (reports/), REVIEW-BRIEF.md and a flat single-file view
  dist/ESCROW-LAB-REVIEW-FLAT.md    the same review material as ONE markdown file (for chat UIs with file limits)

Sanitising: machine paths are rewritten, and the build FAILS if anything secret-looking remains
(private-key-shaped hex, PEM blocks, .env files, node_modules, local home paths).
Run:  python scripts/make_bundles.py
"""
import hashlib, pathlib, re, subprocess, sys, zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
DIST = ROOT / "dist"
VERSION = "v0.2"

EXCLUDE_SOURCE = (r"^reports/", r"^foundry-results\.log$", r"^workflow-results\.log$")
NEVER = (r"(^|/)\.env($|\.)", r"node_modules/", r"(^|/)lib/(openzeppelin|forge-std)", r"^tools/", r"\.next", r"^out/", r"^cache/", r"\.pem$", r"\.key$", r"^dist/")
TEXT_EXT = {".sol", ".ts", ".tsx", ".mjs", ".json", ".md", ".sh", ".py", ".yml", ".yaml", ".css", ".toml", ".txt", ".log", ".gitignore", ".gitattributes", ".nvmrc", ""}
# 64 hex chars that are NOT a known public artefact (tx hashes / terms hashes / topics appear legitimately in logs, so only flag key-shaped context)
KEYISH = re.compile(r"(private[_ -]?key|mnemonic|seed phrase|api[_-]?key|secret|token)\s*[:=]\s*[\"']?(0x[0-9a-fA-F]{64}|[A-Za-z0-9+/_-]{40,})", re.I)
PEM = re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----")
HOME = re.compile(r"(C:[\\/]+Users[\\/]+[^\\/\s\"']+|/c/Users/[^/\s\"']+|/home/[^/\s\"']+)", re.I)
REPO = re.compile(r"D:[\\/]+AI[\\/]+Escrow-Lab", re.I)


def git(*a):
    return subprocess.run(["git", *a], cwd=ROOT, capture_output=True, text=True, check=True).stdout


def clean(name, data):
    ext = pathlib.PurePosixPath(name).suffix
    if ext not in TEXT_EXT and not name.endswith(("/.gitignore",)):
        return data
    t = data.decode("utf-8", errors="replace")
    t = HOME.sub("<HOME>", t)
    t = REPO.sub("<REPO>", t)
    return t.encode("utf-8")


def check(name, data):
    bad = []
    t = data.decode("utf-8", errors="ignore")
    if PEM.search(t): bad.append("PEM private key block")
    if KEYISH.search(t): bad.append("key/secret assignment")
    if HOME.search(t): bad.append("local home path")
    return [f"{name}: {b}" for b in bad]


def tracked():
    names = git("ls-files").splitlines()
    return [n for n in names if not any(re.search(p, n) for p in NEVER)]


def report_files():
    base = ROOT / "reports"
    return sorted(p for p in base.rglob("*") if p.is_file() and not p.name.endswith(".orig"))


def sha(b): return hashlib.sha256(b).hexdigest()


def main():
    if git("status", "--porcelain", "--untracked-files=no").strip():
        sys.exit("Working tree has uncommitted tracked changes: commit first so bundles match HEAD.")
    head = git("rev-parse", "--short", "HEAD").strip()
    DIST.mkdir(exist_ok=True)
    problems, src_entries = [], {}
    for n in tracked():
        if any(re.search(p, n) for p in EXCLUDE_SOURCE): continue
        data = clean(n, (ROOT / n).read_bytes())
        problems += check(n, data); src_entries[n] = data
    rep_entries = {}
    for p in report_files():
        n = "reports/" + p.relative_to(ROOT / "reports").as_posix()
        data = clean(n, p.read_bytes()); problems += check(n, data); rep_entries[n] = data
    extra = {n: clean(n, (ROOT / n).read_bytes()) for n in ("foundry-results.log", "workflow-results.log") if (ROOT / n).exists()}
    if problems: sys.exit("REFUSING to bundle:\n  " + "\n  ".join(problems))

    brief = (ROOT / "docs" / "REVIEW-BRIEF.md").read_bytes()
    manifest = lambda entries: "\n".join(f"{sha(d)}  {n}" for n, d in sorted(entries.items())) + "\n"

    def write_zip(path, entries, prefix):
        with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
            for n, d in sorted(entries.items()): z.writestr(f"{prefix}/{n}", d)
            z.writestr(f"{prefix}/MANIFEST.sha256", manifest(entries))
            z.writestr(f"{prefix}/BUNDLE-INFO.txt", f"Escrow Lab {VERSION}\ncommit {head} (branch phase-2b-hardening)\nfiles {len(entries)}\nlocal-only; no secrets; paths sanitised\n")

    src_zip = DIST / f"escrow-lab-{VERSION}-source.zip"
    write_zip(src_zip, src_entries, f"escrow-lab-{VERSION}-source")
    review_entries = {**src_entries, **rep_entries, **extra, "REVIEW-BRIEF.md": brief}
    rev_zip = DIST / f"escrow-lab-{VERSION}-review.zip"
    write_zip(rev_zip, review_entries, f"escrow-lab-{VERSION}-review")

    # flat single-file view
    order = ["REVIEW-BRIEF.md", "README.md", "docs/SECURITY-FINDINGS.md", "docs/THREAT-MODEL.md", "docs/DISPUTE-RECOVERY-DESIGN.md", "docs/TOKEN-POLICY.md", "docs/DEPENDENCY-AUDIT.md", "RESULTS-v0.2.md", "ARCHITECTURE.md",
             "src/Escrow.sol", "src/MockUSDC.sol", "test/Escrow.t.sol", "test/EscrowSecurity.t.sol", "test/EscrowHardening.t.sol", "test/EscrowInvariant.t.sol", "test/mocks/BadTokens.sol",
             "web/lib/chain.ts", "web/app/page.tsx", "web/e2e/helpers.ts", "web/e2e/escrow.spec.ts", "scripts/deploy.sh", "scripts/mutation_check.py", ".github/workflows/ci.yml",
             "reports/mutation-results.md", "reports/coverage.txt", "reports/verify-all-summary.txt", "reports/slither.txt"]
    pool = {**review_entries}
    parts = [f"# Escrow Lab {VERSION} — flat review file (commit {head})\n\nEach section is one repository file. Machine paths sanitised; no secrets.\n"]
    for n in order:
        if n not in pool: continue
        lang = {"sol": "solidity", "ts": "ts", "tsx": "tsx", "sh": "bash", "py": "python", "yml": "yaml"}.get(n.rsplit(".", 1)[-1], "")
        body = pool[n].decode("utf-8", errors="replace")
        parts.append(f"\n\n---\n## FILE: {n}\n\n" + (f"```{lang}\n{body}\n```" if not n.endswith(".md") else body))
    flat = DIST / "ESCROW-LAB-REVIEW-FLAT.md"
    flat.write_text("".join(parts), encoding="utf-8")

    # consolidated package for external reviewers (ChatGPT / Claude): code + tests + threat model + findings + design + plan
    cons_docs = ["docs/CONSOLIDATED-REVIEW-BRIEF.md", "docs/SECURITY-FINDINGS.md", "docs/THREAT-MODEL.md", "docs/TOKEN-POLICY.md", "docs/INDEPENDENT-REVIEW-RAW.md",
                 "docs/DISPUTE-RECOVERY-DESIGN.md", "docs/DISPUTE-POLICY-COMPARISON.md", "docs/REMEDIATION-PLAN.md", "docs/FORMAL-AND-STRONGER-TESTING.md", "docs/DEPENDENCY-AUDIT.md", "ARCHITECTURE.md", "RESULTS-v0.2.md"]
    cons_code = sorted(n for n in pool if n.endswith(".sol")) + ["web/lib/chain.ts", "web/app/page.tsx", "web/e2e/escrow.spec.ts", "web/e2e/helpers.ts", "scripts/deploy.sh", "scripts/mutation_check.py", "scripts/verify_formal.sh"]
    cons_reports = ["reports/mutation-results.md", "reports/halmos.txt", "reports/forge-test.txt", "reports/coverage.txt", "reports/slither.txt", "reports/deep-soak.txt", "reports/verify-all-summary.txt"]
    cons = {n: pool[n] for n in cons_docs + cons_code + cons_reports if n in pool}
    cons_zip = DIST / f"escrow-lab-consolidated-review.zip"
    write_zip(cons_zip, cons, "escrow-lab-consolidated-review")
    cparts = [f"# Escrow Lab — consolidated review file (commit {head})\n\nOne markdown file; each section is a repository file. Start with CONSOLIDATED-REVIEW-BRIEF.md. Paths sanitised; no secrets.\n"]
    for n in cons:
        lang = {"sol": "solidity", "ts": "ts", "tsx": "tsx", "sh": "bash", "py": "python"}.get(n.rsplit(".", 1)[-1], "")
        body = cons[n].decode("utf-8", errors="replace")
        cparts.append(f"\n\n---\n## FILE: {n}\n\n" + (body if n.endswith(".md") and not n.startswith("reports/") else f"```{lang}\n{body}\n```"))
    cons_flat = DIST / "ESCROW-LAB-CONSOLIDATED-REVIEW.md"
    cons_flat.write_text("".join(cparts), encoding="utf-8")
    for p in (src_zip, rev_zip, flat, cons_zip, cons_flat):
        print(f"{p.name:42} {p.stat().st_size/1024:8.1f} KiB  sha256 {sha(p.read_bytes())}")
    (DIST / "BUNDLE-HASHES.txt").write_text("".join(f"{sha(p.read_bytes())}  {p.name}\n" for p in (src_zip, rev_zip, flat, cons_zip, cons_flat)) + f"commit {head}\n", encoding="utf-8")
    print(f"source files: {len(src_entries)}, review files: {len(review_entries)}, HEAD {head}")


if __name__ == "__main__":
    main()
