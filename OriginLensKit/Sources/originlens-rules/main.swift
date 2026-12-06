// Prints the classification rule reference as Markdown.
// Usage: swift run --package-path OriginLensKit originlens-rules > docs/CLASSIFICATION_RULES.md
import Foundation
import OriginLensClassification
import OriginLensCore

let catalog = RuleCatalog.standard

func stringsEscaped(_ value: String) -> String {
    value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
}

// `--strings` prints the dynamic rule keys for Localizable.strings (see scripts/generate_package_strings.py).
if CommandLine.arguments.contains("--strings") {
    var entries: [String: String] = [:]
    for rule in catalog.rules {
        entries["rule.\(rule.id).explanation"] = rule.explanationTemplate
        for (offset, evidence) in rule.evidence.enumerated() {
            entries["rule.\(rule.id).evidence.\(offset)"] = evidence
        }
        for component in rule.categoryPath {
            entries["rulePath.\(component)"] = component
        }
    }
    for key in entries.keys.sorted() {
        print("\"\(stringsEscaped(key))\" = \"\(stringsEscaped(entries[key] ?? ""))\";")
    }
    exit(0)
}

print("""
# Classification Rule Reference

Generated from `RuleCatalog.standard` (catalog version \(RuleCatalog.version), \(catalog.rules.count) rules).
Regenerate with `swift run --package-path OriginLensKit originlens-rules > docs/CLASSIFICATION_RULES.md`.

## How rules are evaluated

1. **Hard protections first.** `ProtectedPathPolicy` protects system locations (`/System`, `/private`, `/usr`, `/bin`,
   `/sbin`, `/var`, `/Library`, …), the home folder itself, structural folders (`~/Library`, `~/Downloads`, …),
   keychains, credential folders and credential-like files anywhere, other users' folders and volume roots. It also sets
   a *high-risk floor* for preferences, personal app data (Mail, Messages, Photos, Safari…) and cloud-synced folders.
   Rules can never make an item more permissive than this policy.
2. **Highest priority wins.** Rules are evaluated in descending priority; the first matching rule classifies the item.
3. **Scope.** `subtree` rules claim everything below the match (only their `inside` refinements are evaluated there);
   `container` rules are inherited by descendants unless a more specific rule matches, and lower-priority matches inside
   a container can never be more permissive than the container; `item` rules apply to the matched item only.
4. **Stage 2 evidence.** When an item is explained, OriginLens adds age, activity, subtree contents (credentials,
   repositories, databases), installed/running owner apps and download metadata. Stage 2 can make an item stricter; it
   relaxes safety only for stale regenerable data with no signs of use (`Low risk` → `Safe`), installers of apps that are
   already installed, and sandbox containers whose app is no longer installed (`High risk` → `Review required`).
5. **Unknown means review.** Items no rule recognizes get the `Unknown` safety level and the `review` action.

## Rules

\(catalog.markdownReference())
""")
