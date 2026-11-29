---
type: paper
track: [sde, distinguished, low-latency, quant-dev]
level:
status: solid
last_reviewed:
sources:
  - "Santiago Torres-Arias, Hammad Afzali, Trishank Karthik Kuppusamy, Reza Curtmola, Justin Cappos, in-toto: Providing farm-to-table guarantees for bits and bytes, 28th USENIX Security Symposium (USENIX Security 19), pp. 1393-1410, USENIX Association, 2019, https://www.usenix.org/conference/usenixsecurity19/presentation/torres-arias"
  - "Santiago Torres-Arias et al., in-toto: Providing farm-to-table guarantees for bits and bytes (full paper PDF, Sections 2-9, Tables 1-4, Appendices A and B), USENIX Security 19, 2019, https://www.usenix.org/system/files/sec19-torres-arias.pdf"
  - "in-toto Project, in-toto Specification v1.0.0 (dated 2023-06-02; Sections 1.3, 1.5.2, 1.5.4, 4.3.1, 4.3.3, 4.4), in-toto/specification, 2023, https://github.com/in-toto/specification/blob/master/in-toto-spec.md"
  - "in-toto Project, in-toto Specification v0.9 (dated 2017-04-11; Section 4.3.3, the version the paper cites as reference 14), in-toto/docs tag v0.9, 2017, https://github.com/in-toto/docs/blob/v0.9/in-toto-spec.md"
  - "in-toto Project, in-toto-python 3.1.0 source (verifylib.py: in_toto_verify, verify_item_rules, verify_match_rule, verify_threshold_constraints; models/link.py FILENAME_FORMAT; in_toto_run.py, in_toto_verify.py, common_args.py flags), in-toto/in-toto, 2026, https://github.com/in-toto/in-toto/tree/v3.1.0/in_toto"
  - "in-toto Project maintainers (advisory published by GitHub user adityasaky), Functionaries Do Not Perform Verification (GHSA-p86f-xmg6-9q4x), GitHub Security Advisory for in-toto/specification, published 2023-04-04, https://github.com/in-toto/specification/security/advisories/GHSA-p86f-xmg6-9q4x"
  - "Cloud Native Computing Foundation, in-toto project page (accepted 2019-08-14, Incubating 2022-03-10, Graduated 2025-02-10), CNCF, 2026, https://www.cncf.io/projects/in-toto/"
  - "OpenSSF SLSA Steering Committee, SLSA v1.2 Build: Provenance (predicateType https://slsa.dev/provenance/v1 inside an in-toto Statement), OpenSSF, 2026, https://slsa.dev/spec/v1.2/build-provenance"
  - "William Woodruff, Facundo Tuesca, Sigstore and PyPI contributors, PEP 740 - Index support for digital attestations (Status: Final, Resolution 17-Jul-2024), Python Software Foundation, 2024, https://peps.python.org/pep-0740/"
  - "GitHub, Artifact attestations (SLSA v1.0 Build Level 2 by itself, Level 3 with reusable workflows), GitHub Docs, 2026, https://docs.github.com/en/actions/concepts/security/artifact-attestations"
  - "in-toto Project, in-toto-python v3.1.0 release (published 2026-05-04, latest release as of 2026-11), GitHub REST API, 2026, https://github.com/in-toto/in-toto/releases/tag/v3.1.0"
  - "Datadog, datadog_checks_downloader README, pyproject.toml (in-toto==2.0.0, tuf==4.0.0), and CHANGELOG (9.4.1 / 2026-10-01 / Agent 7.85.0), DataDog/integrations-core master, 2026, https://github.com/DataDog/integrations-core/tree/master/datadog_checks_downloader"
  - "in-toto Project, apt-transport-in-toto repository metadata (created 2018-11-21, not archived, last push 2024-09-25), GitHub REST API, 2026, https://github.com/in-toto/apt-transport-in-toto"
  - "Debian Project, apt-transport-in-toto package versions per suite (madison: 0.1.1-2 oldoldstable, 0.1.1-3 oldstable) and Package Tracker entry, Debian, queried 2026-11-28, https://tracker.debian.org/pkg/apt-transport-in-toto"
  - "in-toto Project, apt-transport-in-toto README (develop branch; Options section, NoFail), in-toto/apt-transport-in-toto, 2026, https://github.com/in-toto/apt-transport-in-toto/blob/develop/README.md"
  - "Andres Freund, backdoor in upstream xz/liblzma leading to ssh server compromise, oss-security mailing list, 2024-03-29, https://www.openwall.com/lists/oss-security/2024/03/29/4"
  - "David A. Wheeler, Fully Countering Trusting Trust through Diverse Double-Compiling, PhD dissertation, George Mason University, arXiv:1004.5534, 2010, https://arxiv.org/abs/1004.5534"
---

# Paper: in-toto: Providing Farm-to-Table Guarantees for Bits and Bytes (Torres-Arias et al. 2019)

> [!summary] Scope
> Owns the USENIX Security 2019 paper by Santiago Torres-Arias et al. establishing a cryptographic framework for software supply chain integrity.
> Details supply chain layout policies, authorized step functionaries, signed link metadata tracking materials and products, and end-to-end client verification.
> Grounds software supply chain security, SLSA attestations, and artifact provenance verification in pillar 08.

> [!summary] Claim:
> Securing each step of a software supply chain (signed commits, a hardened build farm, a signed repository) does not secure the chain, because nothing proves that the right steps ran, in the right order, on the output of the previous step.
> in-toto closes that gap with one signed policy and many signed records: a project owner signs a layout naming every step, the keys allowed to perform it, and artifact rules that tie each step's inputs to earlier steps' outputs, and each functionary signs a link listing the hashes of what it consumed and produced.
> The client checks the layout signature and expiry, each step's link signatures against a threshold, the artifact rules, and finally runs inspections on the delivered files.
> The paper's security claim is graceful degradation: with no key compromise the chain cannot be reordered, spliced, or counterfeited, and with a stolen functionary key the damage is bounded by that step's rules and threshold; its own evaluation says in-toto deployments would have caught 83% to 100% of 30 historical attacks.

```mermaid
flowchart TD
    subgraph OWNER["Project owner (offline layout key)"]
        LAY["Layout, signed, with expiry<br/>keys, steps, inspections<br/>artifact rules, thresholds"]
    end
    subgraph CHAIN["Functionaries, one signed link per step"]
        TAG["tag<br/>products: foo.c, foo.po"]
        BUILD["build<br/>materials: foo.c<br/>products: foo"]
        PKG["package<br/>materials: foo, foo.po<br/>products: foo.pkg"]
        TAG -->|"MATCH foo.c<br/>WITH PRODUCTS FROM tag"| BUILD
        BUILD -->|"MATCH foo<br/>WITH PRODUCTS FROM build"| PKG
        TAG -->|"MATCH foo.po<br/>WITH PRODUCTS FROM tag"| PKG
    end
    subgraph CLIENT["Client at install time"]
        V1["1 layout signature, 2 expiry"]
        V2["3 links per step: signatures,<br/>threshold"]
        V3["4 artifact rules over all steps"]
        V4["5 run inspections on the delivered files<br/>6 re-check rules that mention inspections"]
        V1 --> V2 --> V3 --> V4
    end
    LAY -->|"authorizes keys and rules"| CHAIN
    CHAIN -->|"foo.pkg + layout + links"| CLIENT
```

## 1. Bibliographic Metadata

| Field | Value |
| :--- | :--- |
| Title | in-toto: Providing farm-to-table guarantees for bits and bytes |
| Authors | Santiago Torres-Arias (New York University), Hammad Afzali (New Jersey Institute of Technology), Trishank Karthik Kuppusamy (Datadog), Reza Curtmola (New Jersey Institute of Technology), Justin Cappos (New York University), affiliations as printed in the paper |
| Venue | 28th USENIX Security Symposium (USENIX Security 19), Santa Clara, CA, August 14-16, 2019 |
| Pages | 1393-1410 (page 1410 holds the artifact rule definitions of Appendix A and the 30-attack survey table of Appendix B) |
| Publisher | USENIX Association, ISBN 978-1-939133-06-9, open access |
| Primary URL | https://www.usenix.org/conference/usenixsecurity19/presentation/torres-arias |
| PDF | https://www.usenix.org/system/files/sec19-torres-arias.pdf |
| Funding | NSF grants CNS 1801430 and DGE 1565478, per the acknowledgments |
| Specification it describes | in-toto specification v0.9 (released 2017-04-11), cited by the paper as reference 14 and used for its Appendix A |
| Name | "in-toto, Latin for 'as a whole'", per the introduction |
| Lineage | The authors' earlier work on The Update Framework (TUF) and its delegation and offline-key principles, cited as references 100-102 and 121; Torres-Arias, Kuppusamy, and Cappos co-authored Diplomat (NSDI 2016), and Kuppusamy and Cappos co-authored Mercury (ATC 2017), both cited by the paper |

## 2. The Core Problem

A shipped program is the output of a pipeline: a developer commits, a build farm compiles, CI runs tests, a packager assembles a package, and a repository or updater distributes it.
The paper's opening claim is that an attacker who controls any one of those steps can change what leaves it, and that these attacks "misuse processes that are normally trusted" so they are hard to see.
The authors back this with a catalogue of incidents in the introduction: commit access to the Linux kernel and Gentoo, theft of Google search source code, a backdoor in Juniper routers, backdoored Fedora security packages signed on two occasions after a build-system breach, and a CCleaner build backdoored in a build downloaded "over 2 million times".

### 2.1 Why point solutions fail

The paper names two structural limits of existing practice (Section 3):

1. Point solutions that secure one step cannot guarantee the chain as a whole.
   Signed commits control who can change a repository, reproducible builds let several parties compare outputs, and signed repositories protect delivery, but each protects only its own step.
2. Software "rarely (if ever)" ships any record of which tools ran or what they reported, so a fuzzer or static analyzer that ran in CI gives the client nothing it can check.

The motivating example is the Linux Mint compromise: a web server compromise redirected downloads to a modified disk image even though every package inside the image was signed, and the site's published checksums did not match the image; the paper says the lack of verification on the tampered image let attackers build a botnet of about a hundred hosts "in a couple of hours".
Every step-level control was intact, and the failure was that nothing tied the image a user fetched back to the steps that were supposed to have produced it.

Section 3 also names the attack shapes that organize the rest of the design: compromising a weaker step, removing steps from the chain, and tampering with artifacts in transit, which it calls adding steps to the chain; detecting the last two needs metadata about the whole chain (this note's reading).

### 2.2 Threat model

in-toto aims "to minimize the impact of a party that attempts to tamper with the software supply chain" in five scenarios (Section 2.2):

| Scenario | Example the paper gives |
| :--- | :--- |
| Interpose between two steps to change a step's input | Asking a hardware security module to sign a malicious package before repository metadata is created |
| Act as a step, by compromising or coercing its usual party | A hacked compiler inserting malicious code into the binaries it produces |
| Deliver a product for which not all steps were performed | Also covers honest mistakes, such as an accidental development release |
| Include outdated or vulnerable elements | Bundling an outdated compression library with known exploits |
| Deliver a counterfeit product, signed by any keys | in-toto does not mandate how trust is bootstrapped; TUF or a package manager can distribute owner keys |

Key assumptions (Section 2.2, and restated in Section 5.1):

- Verifiers know the project owner's public keys, and the owner's secret key is not compromised.
- The owner knows the public keys of developers, CI systems, and other infrastructure, and the attacker does not hold their secret keys, except in the partial-compromise analysis of Section 5.2.
- Developer host systems are not compromised and there are no rogue developers; "a rogue functionary" is treated as equivalent to a functionary key compromise.

### 2.3 Security goals

The paper lists five security goals plus a practicality requirement (Section 2.3):

| Goal | Meaning |
| :--- | :--- |
| Supply chain layout integrity | The defined steps run in the specified order; none added, removed, or reordered |
| Artifact flow integrity | Artifacts are not altered between steps: if step A creates `foo.txt` and step B uses it, B must use exactly that file, not an earlier version from a prior run |
| Step authentication | Only intended parties perform a step; no release without a sign-off by the right party |
| Implementation transparency | Existing supply chains should not have to change practices to be secured |
| Graceful degradation | Losing some keys must not lose all properties |
| Practicality | Minimal operational, storage, and network overhead |

## 3. Key Innovation

The innovation is not a new cryptographic primitive; it is a policy and evidence model that treats the whole pipeline as the unit of verification.
Four ideas carry it.

1. **A signed layout as the single statement of intent.**
   One document, signed by the project owner, says which steps exist, who may sign each, and what each may consume and produce.
   A client that trusts only the owner's key can then evaluate any delivered product against that intent.
2. **Link metadata as uniform evidence.**
   Whether the functionary is a human tagging a release, a Jenkins job, or a QA team, the same structure is recorded: command, materials with hashes, products with hashes, and byproducts.
3. **Artifact rules that behave like firewall rules.**
   Rules both constrain what a step may touch (`CREATE`, `MODIFY`, `DELETE`, `ALLOW`, `DISALLOW`, `REQUIRE`) and wire steps together (`MATCH ... WITH PRODUCTS FROM <step>`), so artifact flow integrity is checked by hash equality between one step's products and the next step's materials.
4. **Roles, thresholds, and offline keys for graceful degradation.**
   Borrowed from TUF: the layout key is used rarely and kept offline, each step has its own key list, and a step can require `k` signed links that agree.
   Compromising a build key then hurts only what the build step's rules allow, and compromising a threshold step needs `k` keys.

The paper also adds a fifth, pragmatic piece: inspections, commands the client runs on the delivered product (for example, unzip a wheel and check its files against the tagged source), which let the owner express checks the rule grammar cannot.

## 4. Mechanism Details

This section follows the paper's own Sections 3 to 5.
[[In-Toto-Layouts-Link-Metadata-and-DSSE-Attestations]] owns the current specification, the DSSE envelope, and the Attestation Framework; the paper's version differs from today's in places that matter, listed in section 4.9.

### 4.1 Parties and files

| Party | Role in the paper | Holds |
| :--- | :--- | :--- |
| Project owner | Defines the layout; in practice the maintainer or dev-ops team | Layout signing key, kept offline and used rarely |
| Functionary | Performs a step and signs a record of it; a human or an automated system | One key per functionary, listed in the layout |
| Client | Verifies and then uses the delivered product | The owner's public key, obtained out of band |

The client receives three things: the delivered product, the layout, and the link metadata.
There is a one-to-one relationship between a step definition in the layout and a name that its links carry.

### 4.2 The layout

The layout (Listing 1) has five fields:

| Field | Purpose |
| :--- | :--- |
| `expires` | Keeps the supply chain information fresh "and that old delivered products can not be replayed to users" |
| `readme` | Human-readable description |
| `keys` | Public keys of every functionary, referenced by key ID |
| `steps` | The steps to perform and by whom |
| `inspections` | Verification commands the client runs |

A step (Listing 3) carries a unique `name`, a `threshold`, `expected_materials` and `expected_products` (lists of artifact rules), a list of `pubkeys` (key IDs allowed to sign this step's links), and an `expected_command`.
The `threshold` is the minimum number of signed links that must be present; the paper's example is two parties signing the release tag so that an attacker needs two keys.
An inspection looks like a step but has no threshold, because the client itself runs the command.

The paper's running example is a three-step chain (Figure 1, Listings 2 and 4) with an owner "Diana":

- `tag` outputs `foo.c` and a localization file `foo.po`.
- `build` consumes `foo.c` and produces `foo`.
- `package` consumes `foo` and `foo.po` and produces `foo.pkg`, the delivered product.

The `build` step from Listing 4, with the key list written as a placeholder:

```json
{ "_name": "build",
  "threshold": "1",
  "expected_materials": [ ["MATCH", "foo.c", "WITH", "PRODUCTS", "FROM", "tag"] ],
  "expected_products":  [ ["CREATE", "foo"] ],
  "pubkeys": [ "<BOBS_PUBKEY>" ],
  "expected_command": "gcc foo.c -o foo" }
```

### 4.3 Link metadata

A link (Listing 7) records the step `name`, the `command`, `materials` and `products` as path-to-hash maps, `byproducts` (standard output, standard error, return value), and an `environment` object, plus a signature by the functionary's key.
The paper stresses that byproducts exist so a step can attest that it succeeded: a test step returns non-zero when a test fails, and an inspection can require the return value to be 0.
Link metadata is generated by the same structure for every kind of step; a developer making a signed Git commit is one functionary and a CI system another.

Cost note: the paper observes that link size does not scale with package size but with the number of files tracked, and that the largest fields are the signature and the material and product lists (Section 7.1).

### 4.4 Artifact rules

Artifact rules sit in `expected_materials` and `expected_products` and "behave like firewall rules": they decide whether an artifact may be consumed down the chain or created or modified in a step.
Grammar 5 in the body lists `CREATE`, `DELETE`, `MODIFY`, `ALLOW`, and `DISALLOW`, Grammar 6 covers `MATCH`, and only Appendix A defines `REQUIRE`.

| Rule | Meaning in the paper's Appendix A |
| :--- | :--- |
| `ALLOW` | Matched artifacts are allowed as materials or products of this step |
| `DISALLOW` | Matched artifacts are not allowed |
| `REQUIRE` | A pattern must appear as a material or product |
| `CREATE` | Matched products must not appear as materials of this step |
| `DELETE` | Matched materials must not appear as products of this step |
| `MODIFY` | Matched products must appear as materials, and their hashes must differ |
| `MATCH` | Artifacts selected by a source prefix and pattern must match a material or product of a destination step, selected by a destination prefix and pattern |

The `MATCH` grammar (Grammar 6) is `MATCH source_pattern [IN prefix] WITH <MATERIALS|PRODUCTS> [IN prefix] FROM step_name`.
The `IN` clauses exist because steps relocate files: a packaging step may move `.py` files into a `site-packages` directory, so the path in the consumer differs from the path in the producer.
The paper's `MATCH` function (Section 4.1.3):

1. Filter the source artifacts and the destination artifacts with the rule's patterns and prefixes.
2. Strip the `IN` prefixes from the paths.
3. For each filtered source artifact, find the destination artifact with the same path; if there is none, return `FAIL`.
4. If the hashes differ, return `FAIL`; otherwise continue.
5. Return `SUCCESS` when every filtered source artifact had an equal destination.

The artifact-flow guarantee is exactly steps 3 and 4: the hash in one step's products must equal the hash in the next step's materials.
Section 4.9 shows that the specification and the reference implementation do not fail at steps 3 and 4; they skip.

### 4.5 Verification

Section 4.3 gives `Verify_Final_Product(layout, links, project_owner_key)`:

| Pseudocode lines | Check |
| :--- | :--- |
| 2-3 | Layout signature verifies under the project owner key, else `FAIL` |
| 5-6 | Layout expiration is not before today, else `FAIL` |
| 8 | Load functionary public keys from the layout |
| 10-17 | For each step, collect its links and drop every link that does not verify under that step's keys |
| 19-20 | If fewer than `threshold` links survive, error "Link metadata is missing!" |
| 22-23 | Apply artifact rules across all steps; any failure is `FAIL` |
| 25-26 | Run every inspection |
| 28-29 | Re-apply artifact rules to steps plus inspections, because inspections can create or re-create artifacts |

Footnote 1 of the paper states why inspections run only after the steps verify: to avoid executing an inspection on an artifact that a functionary did not create.
A client is therefore never asked to run commands over unverified inputs, which matters because inspections execute arbitrary commands from the layout.

Reading the pseudocode directly shows three things it does not do, all of which the implementation adds or leaves out:

- There is no ordering or timestamp check.
  Order is enforced only to the extent that `MATCH` rules force one step's materials to equal another's products (a reading of the pseudocode, not a claim in the paper).
- There is no check that the `k` links of a threshold step agree with one another; the pseudocode only counts valid signatures.
  The text says threshold steps need functionaries to "report the same results", and the implementation checks it (section 4.9).
- The `expected_command` is never compared, matching the later specification's decision that a mismatch is only a warning.

### 4.6 Layout and key management

The paper gives two ways to revoke a layout (Section 4.4): revoke the key that signed it, or supersede it with a newer layout.
Superseding is also the revocation mechanism for a misbehaving functionary: publish a layout without that functionary's key and "any metadata from such misbehaving functionary is automatically revoked".
The right expiration "depends on the operational security practices of the integrator", and the paper gives no default.
Section 5.2.2 adds that the layout key can itself be a threshold of owner keys, and that because it is used rarely it should be offline.

### 4.7 The security analysis

#### No key compromise (Section 5.1)

With attackers on infrastructure and channels but not on keys, the paper claims three properties:

| Property | Argument in the paper |
| :--- | :--- |
| Artifact flow integrity | Interposing between steps fails because the first link's product hash will not match the next link's material hash; a counterfeit product fails because its hash is not in a link |
| Layout integrity | A product with missing or reordered steps fails because the corresponding links are missing or not in the correct order |
| Step authentication | An attacker cannot supply a link for a step whose key list does not include their key |

The section then states its own boundary: the threat model "requires that the developer's host systems are not compromised" and assumes no rogue developers.
Section 4.9 returns to how a 2023 advisory showed that this boundary is narrower than the first bullet suggests.

#### Four attacks on a compromised key (Section 5.2)

| Attack | Definition | Example in the paper |
| :--- | :--- | :--- |
| Fake-check | Evidence a step ran, but the step generated no products (byproducts still possible) | Forged test-suite result to release a build with failing tests |
| Product modification | A tampered artifact in a step, to be used as material later | Taking over a build farm to produce a backdoored binary |
| Unintended retention | An artifact that should have been destroyed is not | A cleanup step before packaging that leaves exploitable libraries in |
| Arbitrary supply chain control | A tampered or counterfeit delivered product, an alternate supply chain | Owner layout key compromise |

Table 1 of the paper maps compromise to impact by rule shape:

| Key compromised | Compromised step's rules | Next step's rules | Impact |
| :--- | :--- | :--- | :--- |
| Fewer keys than the threshold | any | any | None |
| Step | None (the step creates no products) | any | Fake-check |
| Step | `ALLOW pattern1`, `DELETE pattern2` | `MATCH pattern*` | Unintended retention |
| Step | `[ALLOW or CREATE or MODIFY] pattern` | `MATCH pattern` | Product modification |
| Layout | n/a | n/a | Arbitrary supply chain control |

Three observations from the text sharpen the table:

- The paper assumes a `DISALLOW *` at the end of every rule list as a best practice.
- Unintended retention needs an earlier `ALLOW` whose pattern overlaps the `DELETE` pattern, because "the attacker can leverage the ambiguity of the wildcard patterns" to register an artifact that was meant to be deleted.
- Product modification and unintended retention are limited by the namespace of the rule (the `artifact_pattern`), so a compromised localization step that may only produce `*.po` cannot ship a binary.

Mitigations: raise the threshold, add steps and inspections that limit transformations (the Datadog `unzip` inspection of Section 6.3 is the example), and keep the layout key offline.

#### User response to failure (Section 5.3)

The paper expects users to respond as they do to an unsigned package today: ignore on an ephemeral test VM, treat as serious on a production system processing PCI data.
It proposes no machine-enforced policy, which matches the later specification's non-goal of judging layouts (section 4.9).

### 4.8 A hand-traced example

This trace applies the paper's rules to Diana's chain; it was reasoned through, not run.
Hashes are symbolic: `H(x)` is the hash of the honest content of `x`, and `H'(x)` is the hash of attacker-modified content.

Layout excerpt, writing rules in the specification's list form:

| Step | `expected_materials` | `expected_products` |
| :--- | :--- | :--- |
| `tag` | (none) | `CREATE foo.c`, `CREATE foo.po`, `DISALLOW *` |
| `build` | `MATCH foo.c WITH PRODUCTS FROM tag`, `DISALLOW *` | `CREATE foo`, `DISALLOW *` |
| `package` | `MATCH foo WITH PRODUCTS FROM build`, `MATCH foo.po WITH PRODUCTS FROM tag`, `DISALLOW *` | `CREATE foo.pkg`, `DISALLOW *` |

Honest links: `tag` products `{foo.c: H(foo.c), foo.po: H(foo.po)}`; `build` materials `{foo.c: H(foo.c)}`, products `{foo: H(foo)}`; `package` materials `{foo: H(foo), foo.po: H(foo.po)}`, products `{foo.pkg: H(foo.pkg)}`.

| Attack | What the client sees | Outcome under these rules |
| :--- | :--- | :--- |
| Splice: attacker edits `foo.c` between `tag` and `build`, `build` honestly records the edited file | `build` materials `{foo.c: H'(foo.c)}` vs `tag` products `{foo.c: H(foo.c)}` | `MATCH` finds the path but the hashes differ; per the paper's algorithm, `FAIL` (per the implementation, the material is not consumed and `DISALLOW *` then fails on it) |
| Counterfeit: a different `foo.pkg` delivered | Client hashes the delivered file; it does not equal `package` products `{foo.pkg: ...}` | Fails because the product is not bound to any link |
| Missing step: `build` link absent | Zero valid links for `build`, threshold 1 | "Link metadata is missing!" |
| Unauthorized signer: link for `build` signed by a key not in `build.pubkeys` | The link is dropped as invalid | Same as missing step |
| Replay of old layout | Layout signature valid, `expires` in the future | Passes: the paper's mechanism relies on `expires` only, and cannot detect a still-valid older layout (the specification says TUF is needed) |
| Extra file: `build` also reports `backdoor.so` as a product | Left in the queue after `CREATE foo` | Fails only because of `DISALLOW *`; without it the extra file passes |
| Self-lying functionary: the compromised `build` host reports `{foo.c: H(foo.c)}` while consuming the edited file | Looks identical to an honest link | Passes; needs a threshold of independent builders or reproducible builds to catch |

The last two rows are the two lessons of the paper's own security analysis and the later advisory: rule lists need `DISALLOW *`, and a compromised functionary can sign anything its rules accept.

### 4.9 Where the paper and today's specification and implementation differ

The paper describes specification v0.9.
The table compares it with specification v1.0.0 (2023-06-02) and in-toto-python 3.1.0 (released 2026-05-04 and still the latest release, `verifylib.py`, `models/link.py`) (as of 2026-11, platform-independent).

| Topic | Paper (v0.9 era) | Specification v1.0.0 and in-toto-python 3.1.0 |
| :--- | :--- | :--- |
| Pattern syntax | `artifact_pattern` is "a regular expression for the paths to artifacts", although the v0.9 specification the paper cites already says "bash-style wildcards" | The pattern uses "Unix shell pattern matching conventions" (glob); `verifylib.py` calls `fnmatch.filter` |
| `MATCH` on a missing or unequal artifact | The `MATCH` function returns `FAIL` | Specification pseudocode `continue`s; the artifact is not consumed and stays in the queue |
| When a rule list fails | A failed rule fails verification | Consumption has no effect by itself; only a later `DISALLOW` that finds an unconsumed artifact, or a `REQUIRE` that finds nothing, raises an error |
| End of a rule list | Best practice is to assume a final `DISALLOW *` | An implicit `ALLOW *` ends every list; the specification recommends an explicit `DISALLOW *` |
| Threshold agreement | Pseudocode counts valid signatures only; text says functionaries "report the same results" | `verify_threshold_constraints` raises `ThresholdVerificationError` if the materials or products of the links of a threshold step differ |
| `expected_command` | Listed as a step field, not used in the pseudocode | A mismatch produces only a warning; specification says the field "should not be trusted for security checks" |
| Inspections and step rules | Rules re-applied to steps plus inspections after inspections run | `in_toto_verify` verifies step rules first, then runs inspections, then verifies inspection rules; a source comment notes this "precludes step match rules from referencing inspection artifacts" |
| Sublayouts | Not in the paper | Specification Section 4.5; `verify_sublayouts` runs after `verify_link_signature_thresholds` (the signature count) and before `verify_threshold_constraints` (the agreement check) |
| Signature envelope | Link and layout carry a signature field in the file | Detached from the specification by ITE-5, which recommends DSSE; in-toto-python 3.1.0 offers `--use-dsse` |
| Artifacts | Files; OCI image manifests listed as future work | Abstract artifacts through ITE-4 |
| Link file name | Not specified | `{step_name}.{keyid:.8}.link` in `models/link.py` (specification text says "first six bytes" of the key ID) |
| Functionary threat model | Section 5.1 claims an attacker who compromises no key cannot interpose between steps | GHSA-p86f-xmg6-9q4x (High, published 2023-04-04) shows a tampered product can compromise the next functionary and fake its link; the advisory says in-toto is not designed to protect against compromise of individual functionaries beyond thresholds |

The advisory is the most consequential difference.
Its attack modifies the product in transit so that the product itself compromises a subsequent functionary, which then records the original hashes as its materials.
The client then sees a consistent chain, which is exactly the "interpose between two consecutive steps" case the paper's Section 5.1 says cannot happen without a key compromise.
The paper hedges this itself ("a rogue functionary is equivalent to a key compromise"), but its first bullet presents the property as unconditional.

## 5. Evaluation and Limitations

### 5.1 What the paper measured

Three real deployments (Section 6), one cost study (Section 7.1), and one retrospective attack study (Section 7.2).
There is no controlled experiment comparing protected and unprotected pipelines.

#### The three deployments

| Deployment | Shape | What it showed |
| :--- | :--- | :--- |
| Debian rebuilder constellation | Independent institutions rebuild Debian packages and sign in-toto links; `apt-transport-in-toto` verifies them at install; package is accepted when `k` of `n` rebuilders agree | A threshold can encode "this build was reproduced"; an attacker needs `k` rebuilders and the Debian build farm; owner keys bootstrapped through existing package-manager trust |
| Cloud native builds (Control Plane, kubesec) | A Jenkins plugin records link metadata from worker nodes that act as functionaries, a metadata store aggregates links, and a Kubernetes admission controller verifies before provisioning | Container images, not just files, are the artifacts; the authors flag OCI image manifests as future work |
| Datadog agent integrations | `tag` (signed with a Yubikey), `wheels-builder`, `wheels-signer`, and an `unzip` inspection; TUF distributes the root of trust, the layout, and the layout's keys | End-to-end verification that a wheel contains exactly the released source; TUF adds replay, rollback, and freshness protection that in-toto lacks |

The Datadog layout keeps `wheels-builder` and `wheels-signer` separate because packaging Python source can execute arbitrary code (the paper's reasoning: a compromised repository could inject code run at packaging time), so a compromise of the builder must not yield the signer's keys.
The inspection unzips the wheel and requires that its Python and YAML files equal the `tag` step's products, so "a compromised pipeline" cannot make users trust a wheel with source Datadog developers never released.

The paper's reason for pairing with TUF is worth repeating: TLS protects against man-in-the-middle but not against a compromised repository server, which could switch the public keys used to verify the layout; X.509 lacks in-band revocation and rotation.

#### Overhead (Section 7.1, Datadog, repository mirrored 2019-02-08)

| Row as printed in Table 2 | Package | Python metadata | TUF | in-toto links | in-toto layout | in-toto total (summed here) |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| RSA 4096 | 74.02% | 0.83% | 5.51% | 16.75% | 2.89% | 19.64% |
| DSA 1024 and ed25519 | 74.48% | 0.84% | 5.54% | 16.35% | 2.79% | 19.14% |
| optimized | 79.56% | 0.90% | 5.92% | 10.65% | 2.97% | 13.62% |

All metadata is zlib-compressed.
The paper's prose says in-toto takes "about 19%" of the repository and, in the optimized configuration, 13%; the last column is my sum of the two in-toto columns, so the 19% matches the second row better than the first.
The paper says in-toto metadata is almost four times TUF's storage; the sums above give 3.6 times (RSA 4096 row), 3.5 times (second row), and 2.3 times (optimized row) (derived).

Other numbers from the same section:

- Layout 42 KB against 148 KB for all links, about 3.5 times (derived from the paper's figures); the paper's "approximately 6 to 3 times smaller" matches the Table 2 ratios of links to layout, 5.8, 5.9, and 3.6 across the three rows (derived).
- Signatures (4096-bit OpenPGP on a Yubikey, or 4096-bit PEM keys) account for almost half the in-toto metadata size.
- Metadata is below 44% of package size for most packages, reaches about 64% at the 90th percentile and 103% in the worst case, `cisco_aci`, which packages 12 of the 316 files tracked by the `tag` step.
- The authors' explanation is that links track files that never reach the wheel (test suites, fixtures, icons), so tracking only what is packaged shrinks the metadata.
- Verification added "less than 0.6 seconds" in all cases on an Intel i7-6500U with 8 GB of RAM, dominated by signature verification and so bounded by the number of links (steps times threshold).

#### The 30-attack survey (Section 7.2, Tables 3 and 4)

The authors catalogued 30 historical supply chain incidents and asked whether each would have been detected by each of the three deployments.

- 23 of 30 involved no compromised key; the paper says none of the three deployments would have been affected because client verification can detect extraneous artifacts or a malicious delivered product.
- 7 of 30 involved a key compromise (one, NotPetya, was assumed to).
- Table 4's access-level column, counted here: publishing infrastructure 20, code repository 7, build system 4 (CCleaner is labeled both build system and publishing infrastructure).

| Attack (key compromised) | Datadog | Reproducible Builds | Cloud Native |
| :--- | :--- | :--- | :--- |
| Keydnap (stolen Apple developer certificate) | detected | detected | detected |
| backdoored-pypi (developer ssh key) | detected | detected | detected |
| CCleaner | detected | detected | missed |
| RedHat breach | detected | detected | missed |
| NotPetya (assumed key) | detected | missed | missed |
| Operation Red | detected | missed | missed |
| KingSlayer | detected | missed | missed |

The paper's reasons: CCleaner and RedHat are stopped by the Reproducible Builds deployment because it thresholds the build step, and by Datadog because it does not build binaries in its infrastructure; Operation Red, NotPetya, and KingSlayer are stopped only by Datadog, because it thresholds the packaging step; the Cloud Native deployment has no thresholds and detects none of these five sophisticated key-compromise cases.
Totals (derived): Cloud Native 23 + 2 = 25 of 30 (83%), Reproducible Builds 23 + 4 = 27 of 30 (90%), Datadog 30 of 30 (100%), matching the introduction's "between 83% - 100%" and the Section 7.2 key takeaway.

### 5.2 Limits the paper admits

- The security properties assume honest, uncompromised developer hosts and no rogue developers (Section 5.1).
- The project owner's key is assumed uncompromised, and the layout, if its key falls, gives the attacker "arbitrary supply chain control".
- Freshness is not solved by in-toto alone; Datadog needs TUF for replay and rollback protection.
- Storage cost (about 19% in the Datadog repository) is something "plenty of work needs to be done" to reduce.
- Trust bootstrap is out of scope; the paper cites TUF and package managers.

### 5.3 Limits it does not state, or states weakly

These are my assessments, not claims of the paper.

- **The attack survey is a counterfactual.**
  The authors classified incidents themselves and reasoned about what the layouts would have caught; nothing was replayed against real pipelines.
  The 23 "no key compromise" cases are credited as detected on the premise that a layout with tight rules and a client that verifies it existed, which none of those victims had.
- **Publishing infrastructure dominates the sample.**
  Twenty of the 30 incidents involved publishing infrastructure, where a signed repository with TUF's compromise resilience also helps; in-toto's marginal contribution is clearest in the build-system and code-repository cases.
- **The sample includes non-malicious incidents.**
  The threat model counts honest mistakes, and Table 4 lists "Buggy Windows" and "Buggy Mac", whose citations (68 and 37) are both in the threat model's honest-mistake group.
- **Detection relies on the layout author.**
  The specification says plainly that a layout can be configured to skip code review and build on an untrusted server, and that in-toto will not judge it.
- **Self-reported hashes.**
  A functionary reports its own materials; the advisory shows that a compromised functionary can report the pre-tamper hashes.
  Thresholds help only when the `k` functionaries are independent and the step is deterministic, since agreement needs identical hashes.
- **Per-file hashing does not say which file mattered.**
  Layouts that track every file (as Datadog's did, including Python metadata) are heavy; layouts that track few files miss changes.
- **The dollar and effort side is unmeasured.**
  The paper reports bandwidth, storage, and verification time, but not layout authoring cost, key-management labor, or how often rules produce false failures.

## 6. Industry Impact

Facts below were checked against the sources in the front matter (as of 2026-11).

| Area | Verified fact |
| :--- | :--- |
| CNCF | in-toto was accepted to CNCF on 2019-08-14, moved to Incubating on 2022-03-10, and moved to Graduated on 2025-02-10 |
| SLSA | SLSA v1.2 Build Provenance is "a predicate type within the in-toto attestation framework", with `predicateType` of `https://slsa.dev/provenance/v1` inside a Statement whose `_type` is `https://in-toto.io/Statement/v1` |
| PEP 740 (Python indexes) | The Final-status PEP, resolved 17-Jul-2024, encodes the attestation statement as a v1 in-toto Statement and treats it as opaque bytes, avoiding canonicalization |
| GitHub | Artifact attestations alone provide SLSA v1.0 Build Level 2; Level 3 needs builds in a reusable workflow |
| Datadog | The `datadog_checks_downloader` still uses TUF and in-toto: `pyproject.toml` pins `in-toto==2.0.0` and `tuf==4.0.0`, and the changelog's newest entry is 9.4.1 dated 2026-10-01 for Agent 7.85.0 |
| Debian transport | The `in-toto/apt-transport-in-toto` repository is not archived (last pushed 2024-09-25), and Debian ships the package as 0.1.1-3 in oldstable (bookworm) and 0.1.1-2 in oldoldstable (bullseye) but in no newer suite; its README says the `NoFail` option is for a slow roll-out and should be disabled once there is a broad network of rebuilders, so the note makes no claim that it is used in production |

What carried forward and what did not:

- **The attestation half won.**
  The ecosystem standardized on single signed statements about a subject in the in-toto Statement format; SLSA provenance and PEP 740 attestations are the two verified examples above.
  [[SLSA-Framework-Build-and-Source-Tracks]] defines the levels, and [[Sigstore-Keyless-Signing-Cosign-Fulcio-and-Rekor]] covers keyless signing of those statements.
- **The layout half asks much more of its owner.**
  Multi-party layouts with thresholds and inspections need an owner who writes and signs policy, which is a heavier commitment than emitting one provenance statement per build.
  This note makes no adoption-rate claim for full layouts; the verified examples above are single attestations, and no source consulted counts layout deployments.
- **The reproducibility link was foreseen.**
  The paper's Debian deployment is a threshold of rebuilders, which is the same idea [[Paper-Reproducible-Builds-Lamb-Zacchiroli]] and [[Reproducible-Builds-as-a-Security-Control]] build on.
- **The compiler-trust link.**
  The paper cites Thompson (reference 136) and Wheeler's Diverse Double-Compiling (reference 144) as a way to verify compiler executables through multi-party checks in the reproducible-builds context; see [[Paper-Reflections-on-Trusting-Trust]].

## 7. Concept Grounding

| Concept note | Relation to this paper |
| :--- | :--- |
| [[In-Toto-Layouts-Link-Metadata-and-DSSE-Attestations]] | Owns today's specification, verification order, DSSE envelope, and Attestation Framework; this note owns the 2019 design and its evidence |
| [[SLSA-Framework-Build-and-Source-Tracks]] | SLSA provenance is an in-toto predicate; the framework's levels are policy over attestations |
| [[Reproducible-Builds-as-a-Security-Control]] | The threshold-of-rebuilders pattern from the Debian deployment |
| [[Hermetic-and-Reproducible-Builds]] | Why independent functionaries can produce identical hashes at all |
| [[Sigstore-Keyless-Signing-Cosign-Fulcio-and-Rekor]] | The signing and transparency layer that replaced long-lived functionary keys for many deployments |
| [[Case-Study-SolarWinds-Orion-SUNBURST]] | A build-host compromise of the kind the self-reporting limit applies to |
| [[Case-Study-XZ-Utils-Backdoor-CVE-2024-3094]] | A release-artifact versus source-tree gap that a layout can expose only if an independent party owns the layout |
| [[Drill-Supply-Chain-Verify-and-Reject-Forged-SLSA-Provenance]] | Hands-on verification and rejection of forged attestations |

## 8. Pitfalls

> [!warning] Pitfall: omitting `DISALLOW *`
> The specification ends every rule list with an implicit `ALLOW *`, and in the reference implementation consuming artifacts has no effect by itself.
> A `MATCH` that finds a mismatched hash only leaves the artifact in the queue; nothing fails unless a later `DISALLOW` sees it.
> Without an explicit final `DISALLOW *`, a tampered or extra file passes.
> The paper recommends the final `DISALLOW *`, and every rule list should carry it.

> [!warning] Pitfall: treating a signed attestation as a verified chain
> A signed provenance statement is one functionary's claim about one step.
> Without a layout or equivalent policy that says which identities may attest to which step and how steps connect, a valid signature from the wrong party, or for a different subject, still verifies.
> See the layout-versus-attestation discussion in [[In-Toto-Layouts-Link-Metadata-and-DSSE-Attestations]].

> [!warning] Pitfall: a threshold of builders that are not independent
> `k` links that all come from the same CI system, the same signing service, or the same image share a failure.
> The Debian design needed independent institutions running rebuilders.
> Verification also requires equal hashes (the implementation checks materials and products equality), so non-reproducible builds fail a threshold of 2 with a "have different artifacts" error even when nobody is attacking.

> [!warning] Pitfall: trusting `expected_command` and byproducts
> The specification says `expected_command` can be forged and a mismatch only warns, and byproducts are not verified by the default routine.
> Enforce checks on return values and output through inspections, not by trusting a field.

> [!warning] Pitfall: wildcard overlap
> A broad `ALLOW` before a narrower `DELETE` or `CREATE` lets the compromised functionary register artifacts the narrow rule was meant to forbid (the unintended-retention row of Table 1).
> Order rules from specific to general and end with `DISALLOW *`.

> [!warning] Pitfall: replay of a still-valid layout
> Layouts expire, but an older unexpired layout verifies.
> Distribute layouts and keys through a freshness-protected channel, as Datadog did with TUF, and keep expirations short enough to bound the window.

> [!warning] Pitfall: tracking more files than the product contains
> The paper's worst case, `cisco_aci`, tracked 316 files in the `tag` step and shipped 12.
> Track what you ship, or accept link sizes that grow with the repository and not the package.

> [!warning] Pitfall: online layout key
> The paper's design assumes a rarely used, offline layout key; a layout key on the CI server makes the owner compromise, which is arbitrary supply chain control, the same as a build host compromise.

## 9. At Scale

The paper's evidence is one repository of more than 111 packages, three deployments, and a pipeline of a few steps.
The decision rules below extend it to fleets of 1,000 to 50,000 engineers; they are my recommendations, grounded in the paper's numbers where marked.

| Situation | Decision rule | Why |
| :--- | :--- | :--- |
| Ten services, one pipeline, one security team | Emit one provenance statement per build and verify identity plus subject digest at deploy; skip multi-party layouts | A layout's authoring and key-management cost buys little when one team owns every step |
| Releases that cross trust boundaries (vendor to customer, org to org) | Use a signed layout with per-step keys and `DISALLOW *` | The owner and the functionaries are different parties; that is the case the paper designs for |
| Steps whose compromise would be catastrophic (release build, signing) | Require threshold 2 or more with independent infrastructure, and require reproducible output | The paper's survey: thresholds are what moved Reproducible Builds to 90% and Datadog to 100% |
| Highly regulated deploys | Enforce verification at admission (the kubesec pattern: a Kubernetes admission controller queries a metadata store) | Verification belongs where the artifact is consumed |
| Metadata volume | Track only shipped artifacts; budget roughly the paper's 13% to 19% of repository size for metadata and recheck on your own data (as of 2019-02 for a Python wheel repository, not a general constant) | The paper's own range depended on files tracked and signature algorithm |
| Verification latency | Plan on signature checks proportional to steps times threshold; the paper measured under 0.6 seconds on a laptop-class Intel i7-6500U | Verification cost is dominated by signature checks |
| Key custody | Offline layout key held by multiple owners; per-step keys on hardware tokens for human steps and short-lived credentials for machine steps | Offline keys bound arbitrary control; per-step keys bound the blast radius of one theft |
| Rollout | Start in audit mode: verify and log, do not block, until false-failure rate is known | The paper reports no false-failure data, so measure yours |

## 10. Practice Drill

> [!tip] Practice Drill:
> 1. On paper, write Diana's three-step layout from section 4.8 with `DISALLOW *` on every list, then write each of the seven attack rows and decide the exact rule or check that fires.
> 2. Remove the `DISALLOW *` from `build`'s `expected_products` and re-evaluate the "extra file" row.
> 3. Optional, on a throwaway directory: `pip install in-toto`, record a `tag` and `build` link with `in-toto-run --step-name <name> --materials <paths> --products <paths> --signing-key <key> -- <command>`, write a layout, sign it, and run `in-toto-verify --layout <layout> --verification-keys <pubkey> --link-dir <dir>`.
>    The flags `--step-name`, `--materials`, `--products`, `--signing-key`, `--layout`, `--verification-keys`, and `--link-dir` appear in in-toto-python 3.1.0's argument definitions; this note did not run the commands.
> 4. Edit a material between the two steps and confirm the failure message names the rule.

## 11. Interview Questions

> [!question] L5: What are in-toto's three parties and three kinds of artifact, and what does the client check first?
>
> > [!success]- Answer
> > The parties are the project owner (writes and signs the layout), functionaries (perform steps and sign links), and the client (verifies the product).
> > The artifacts are the layout, the link metadata, and the delivered product.
> > The client first verifies that the layout is signed by the owner key it trusts and that the layout has not expired, because everything else is evaluated against that policy.

> [!question] L5: Why does verification run inspections only after the steps verify?
>
> > [!success]- Answer
> > Inspections are commands in the layout that the client executes on the delivered files.
> > The paper's footnote 1 says they run only after all steps are verified "to avoid executing an inspection on an artifact that a functionary did not create".
> > The reference implementation keeps this order and notes a consequence: step `MATCH` rules cannot reference inspection artifacts.

> [!question] L5: Predict the output. A `build` step has `expected_products` of `["CREATE", "foo"]` and `["ALLOW", "*.o"]`, with no `DISALLOW`. Its link reports products `foo` and `evil.so`, and no materials. Does verification of this list pass?
>
> > [!success]- Answer
> > It passes.
> > `CREATE foo` consumes `foo` (it is a product and not a material), `ALLOW *.o` consumes nothing, and `evil.so` stays in the queue.
> > Consumption has no effect by itself, and the specification gives every list an implicit `ALLOW *`, so no rule rejects the leftover file.
> > Adding `["DISALLOW", "*"]` as the last rule makes it fail on `evil.so`, which is the paper's recommended practice.

> [!question] L6: Debug this. A threshold-2 `build` step with two independent rebuilders fails verification with "Links ... have different artifacts!" and no attack is suspected. What happened and what are your options?
>
> > [!success]- Answer
> > The check `verify_threshold_constraints` in in-toto-python requires every link of a threshold step to report equal materials and products.
> > Two honest rebuilders produced products with different hashes, the classic cause being an embedded timestamp, build path, file ordering, or locale in the output.
> > Fixing it means making the build reproducible so the rebuilders agree bit for bit, as in the Debian rebuilder deployment; see [[Reproducible-Builds-as-a-Security-Control]] and [[Hermetic-and-Reproducible-Builds]].
> > Do not lower the threshold to 1 to make it pass, because the agreement is the property you are buying.

> [!question] L6: The paper's Section 5.1 says that without a key compromise an attacker cannot interpose between two consecutive steps. Evaluate that claim against GHSA-p86f-xmg6-9q4x.
>
> > [!success]- Answer
> > The claim holds when functionary hosts are honest: a modified product has a hash that will not match the next link's materials.
> > The advisory (High, published 2023-04-04) shows that a product tampered in transit can compromise the next functionary, which then records the original, pre-tamper hashes as its materials and so yields a consistent chain.
> > The paper itself says its model assumes uncompromised host systems, but its first bullet reads as unconditional.
> > The advisory's recommended mitigation is to sandbox functionaries: strictly separate the routines that generate and sign link metadata from the step's own code (it notes `in-toto-record` already uses separate processes).
> > Its other workarounds are giving each functionary a partial layout to verify before it runs, and a custom check of only the preceding link, which the advisory says is not recommended; beyond that, use thresholds of independent functionaries.

> [!question] L6: Why is a `MATCH` rule alone not enough to enforce artifact flow?
>
> > [!success]- Answer
> > In the specification and the reference implementation a `MATCH` that finds no destination artifact, or an unequal hash, simply does not consume the artifact.
> > Enforcement comes from a later `DISALLOW *`, which fails on any unconsumed artifact.
> > The paper's own `MATCH` function returns `FAIL` immediately, which is stricter than what shipped, so a layout written from the paper's pseudocode behaves differently from the implementation.

> [!question] L7: Reconstruct the unintended-retention row of Table 1 and design the rules for a `cleanup` step that must delete `*.tmp` before packaging.
>
> > [!success]- Answer
> > The row requires a compromised step whose rules are `ALLOW pattern1` then `DELETE pattern2` with overlapping patterns, and a next step whose rules are `MATCH pattern*`.
> > The attacker registers a file under `pattern1` that should have been deleted, and the next step accepts it.
> > A safe `cleanup` step lists `DELETE *.tmp` before any `ALLOW`, makes the `ALLOW` patterns narrow and disjoint from `*.tmp`, and ends with `DISALLOW *`; the next step lists `DISALLOW *.tmp` before its `MATCH` rules and ends with `DISALLOW *`.
> > An inspection that lists the final archive and fails on `*.tmp` backs it up.

> [!question] L7: Explain why the Datadog layout has a separate `wheels-signer` step and an `unzip` inspection, and what TUF adds.
>
> > [!success]- Answer
> > Building a wheel can run arbitrary code from the repository's `setup.py`, so the builder is treated as exposed, and the step that signs the wheels is separate so that compromising the builder does not yield the signing keys.
> > The `unzip` inspection extracts the wheel and checks its files equal the `tag` step's products, so a compromised pipeline cannot make users accept source never released by developers.
> > in-toto cannot say which layout or keys are current or defend against rollback and replay; TUF distributes the root of trust, the layout, and its keys with revocation, rotation, and freshness.

> [!question] L7: A colleague says "the paper proved in-toto would stop 83 to 100 percent of historical attacks". Critique.
>
> > [!success]- Answer
> > It was a retrospective classification of 30 incidents by the authors, not an experiment, and it credits detection on the premise that a tight layout and a verifying client existed.
> > The 23 no-key-compromise cases are credited largely to the artifact-flow rules; the 7 key-compromise cases depend on thresholds, which only two of the three deployments had.
> > Twenty of 30 involved publishing infrastructure, where signed metadata with TUF also helps, and the sample includes honest mistakes.
> > The figures show the design is plausible for those incidents, not a measured detection rate.

> [!question] L8+: Argue whether an in-toto layout would have caught the XZ backdoor (CVE-2024-3094).
>
> > [!success]- Answer
> > Andres Freund's report says one portion of the backdoor was solely in the distributed tarballs for 5.6.0 and 5.6.1, while the upstream repository was also backdoored; see [[Case-Study-XZ-Utils-Backdoor-CVE-2024-3094]].
> > A layout where `build` must `MATCH` its materials with the products of a `tag` step taken from version control, with `DISALLOW *`, would flag a tarball that carries files absent from the tag, so the mechanism fits that portion and says nothing about malicious content committed to the tree itself.
> > The practical limit is who owns the layout and signs the links: the attacker was a project maintainer with release authority, so a layout owned and run by the same maintainer is not an independent control.
> > It helps when a downstream party (a distribution) owns the layout and the release-to-tag comparison, or when thresholds include functionaries outside the maintainer's control.

> [!question] L8+: You run supply chain security for 20,000 engineers. Decide between full in-toto layouts and per-build SLSA provenance, and justify.
>
> > [!success]- Answer
> > Default to per-build provenance verified at deploy, because one team owning the pipeline gets most of the value without layout authoring and multi-party key custody (see [[SLSA-Framework-Build-and-Source-Tracks]]).
> > Use a full layout for artifacts that cross a trust boundary or whose release steps are split across teams, and require thresholds with independent, reproducible rebuilds for the highest-impact steps.
> > Start in audit mode, measure false failures and metadata size on your own repositories, and enforce at the consumption point such as an admission controller.
> > Downside: layouts add policy authoring and key management; that cost is the price of the multi-party guarantees the paper targets.

## 12. Further Reading

- Torres-Arias et al., in-toto paper (USENIX Security 2019), https://www.usenix.org/system/files/sec19-torres-arias.pdf - the primary source for everything in sections 1 to 6.
- in-toto Specification v1.0.0 and the archived v0.9 - the normative rule grammar and the delta from the paper.
- in-toto-python `verifylib.py` at v3.1.0 - the executable verification order, `fnmatch` matching, and threshold agreement.
- GHSA-p86f-xmg6-9q4x - the functionary-verification advisory that qualifies Section 5.1.
- SLSA v1.2 Build Provenance - how the attestation half is consumed today.
- PEP 740 - an example of a package index adopting in-toto Statements.
- Wheeler, Fully Countering Trusting Trust through Diverse Double-Compiling - the compiler-trust defense the paper cites for multi-party compiler verification.
- Datadog `datadog_checks_downloader` - a production TUF plus in-toto client that is still maintained.

## 13. See Also

- [[In-Toto-Layouts-Link-Metadata-and-DSSE-Attestations]]
- [[SLSA-Framework-Build-and-Source-Tracks]]
- [[Sigstore-Keyless-Signing-Cosign-Fulcio-and-Rekor]]
- [[Reproducible-Builds-as-a-Security-Control]]
- [[Case-Study-SolarWinds-Orion-SUNBURST]]
- [[Case-Study-XZ-Utils-Backdoor-CVE-2024-3094]]
- [[Drill-Supply-Chain-Verify-and-Reject-Forged-SLSA-Provenance]]

## Related

- Prerequisites: [[Paper-Reflections-on-Trusting-Trust]]
- Next: [[Paper-Reproducible-Builds-Lamb-Zacchiroli]]
