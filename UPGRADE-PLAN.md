# Upgrade Plan — BikeBikeBike (bikebike.org)

**Status:** draft for review
**Opened:** 2026-12-23
**Scope:** modernise the Ruby/Rails stack and rebuild a runnable test suite.
Explicitly *not* in scope: feature work, the PageForms/wiki project, content changes.

---

## 1. Why

The app runs, and runs well — this is maintenance, not rescue. But three things
are true at once:

1. **The runtime is long past end-of-life.** Ruby 2.5.9 (EOL 2021-03-31) and
   Rails 4.2.8 receive no security fixes. `pg 0.21.0` and `nokogiri 1.12.5`
   are years behind.
2. **There is no runnable test suite.** It cannot start (see §6), so no change
   — including this upgrade — can be validated automatically.
3. **CI is dead.** The only config is a stale `.travis.yml` (Ruby 2.3.1 /
   Ubuntu Trusty; Travis stopped free OSS builds years ago).

The order matters: **the test suite is the prerequisite for the upgrade, not a
follow-up.** A stepwise Rails migration is only safe if you can tell a
regression from pre-existing bit-rot at each rung.

---

## 2. Current state (verified 2026-12-23)

### Runtime

| Component | Version | Note |
|---|---|---|
| Ruby | 2.5.9p229 | EOL 2021-03-31 |
| Rails | 4.2.8 | pinned `rails (= 4.2.8)` in Gemfile.lock |
| Rack | 1.6.13 | held down by `sidekiq 5.2.8` (`rack < 2.1.0`) |
| pg | 0.21.0 | pinned exactly in Gemfile |
| Sprockets / uglifier | 4.1.1 / 4.2.0 | |
| Unicorn / Sidekiq | 6.1.0 / 5.2.8 | |
| nokogiri | 1.12.5 | security updates pending |
| Haml | 6.1.1 | surprisingly current |

### Custom gems (the real risk)

Six are git-pinned with `!` in the lock — these, not Rails, are the likely
source of "will almost definitely cause breakage":

| Gem | Source | Risk |
|---|---|---|
| `bikecollectives_core` | **git.bikeshopi.dev** (ours) | Under our control — can be patched in-house |
| `lingua_franca` | github.com/lingua-franca | **High.** Deeply woven into i18n/translation; owns the `_` helper, the translation tables, the `rake i18n` gate |
| `marmara` | github.com/lingua-franca | Medium — CSS test tooling, test-only |
| `bumbleberry` | github.com/bumbleberry | Medium |
| `to_spreadsheet` | github.com/glebm | Low — maintainer is active |
| `sorcery` | **fork** `tg90nor/.../make-facebook-provider-use-json-token-parser` | Medium — a personal fork of auth; check if upstream merged it, else we maintain it forever |

Also `ianfleeton-paypal-express 0.8.7` — an old PayPal Express gem; verify the
API it calls still works before investing in it.

### Deployment / environment

- Docker Compose; live code in the `bikebikebike` **volume** (`/app/BikeBike`),
  not baked into the image. `RAILS_ENV=production`, Unicorn + Sidekiq.
- **Precompiled assets are gitignored** (`/public/assets`) and live only in the
  volume — a fresh clone must run `rake assets:precompile`.
- `config.assets.compile = true` in production (on-the-fly fallback on).
- **A `preview` environment exists** (`config/environments/preview.rb`,
  `preview-en.bikebike.org` URLs) — this is our staging target for rollouts.
- Three locales (en/es/fr) served by subdomain; translation data also lives in
  DB tables (`translations`, `dynamic_translation_records`, `translation_followers`).
- Ofelia cron jobs (error digest 03:55 UTC, daily browserslist refresh) — working, keep.

---

## 3. Strategy

```
Phase 0  Test harness + CI          ← do first, everything else depends on it
Phase 1  Ruby / Rails ladder        ← one rung at a time, suite green between rungs
Phase 2  Dependency modernisation
Phase 3  Dead infrastructure cleanup
Phase 4  Preview rollout + verification
```

**Ground rules**

- One rung per PR/branch. Suite green before the next rung. No "big bang".
- Never run the test suite against a database that matters (see §6.3).
- Production is deploy-only: code reaches it via git + `assets:precompile`,
  never by hand-editing the volume.
- Every rung must be revertible: tag `pre-<rung>` before merging.

---

## 4. Phase 0 — Test harness (prerequisite)

**Sizing: M–L. This is the phase that unblocks everything else.**

### 0.1 Fix the test-database hazard (do this first — it is a footgun today)

There is no `config/database.yml`. `RAILS_ENV=test` therefore falls back to
`DATABASE_URL`, which points at the **production** `bike_bike` database — and
Cucumber runs `DatabaseCleaner.strategy = :truncation`.

> Running the suite as-is would truncate production tables.

Fix: add a real `config/database.yml` with a `test:` entry (and keep
`DATABASE_URL` as the production override), **or** document and enforce a
mandatory `DATABASE_URL=.../bike_bike_test` prefix. Prefer the file: it makes
the safe path the default. Verify with
`RAILS_ENV=test rails runner "puts ActiveRecord::Base.connection.current_database"`
→ must print `bike_bike_test` *before* any `db:schema:load`.

A scratch `bike_bike_test` (45 tables) already exists from the 2026-12-23 audit.

### 0.2 Make Cucumber boot

Two independent, pre-existing walls:

1. `config/cucumber.yml` (commit `a04a72d`, **2014**) uses `--tags ~@wip`.
   Cucumber ≥4 removed the `~` syntax. Fix: `not @wip`.
2. **Inside the `cucumber-rails-1.4.0` gem**, `hooks/active_record.rb` registers
   `Before('~@javascript')`. Not fixable from our repo.

Root cause: `Gemfile` leaves `gem 'cucumber'` **unpinned**, so the lock drifted
to `cucumber 7.1.0` while `cucumber-rails` stayed at `1.4.0` — an incompatible
pair. The suite has been unrunnable since that lock was written.

Fix: pin `gem 'cucumber', '~> 3.1'` (the lock already carries a
`cucumber >= 3.1` requirement from another gem, so 3.1 satisfies all
constraints), `bundle install`, re-lock.

### 0.3 Replace the browser driver

Every feature uses `Capybara.default_driver = :bb_poltergeist`, and **PhantomJS
is not installable**: no apt candidate, no gem, not on host or in container.
The old `.travis.yml` fetched it from a third-party mirror; PhantomJS has been
EOL since 2018 — do not reintroduce an unmaintained binary.

Fix: migrate to headless Chrome — **Cuprite** (drop-in Poltergeist successor,
same API) preferred; Selenium + chromedriver as fallback. This is also Phase-3
cleanup and a prerequisite for Phase 1, so do it once, properly.

*Fallback if time-boxed:* provision PhantomJS **only** in a non-production test
image. Explicitly not on the prod host.

### 0.4 Establish a baseline

Run the suite on **untouched master** in the isolated environment and record
the pass/fail per feature. This is the number that makes every later rung
interpretable — without it, "2 failures" is meaningless (they may have been
there for years).

Expect pre-existing failures. Triage into: *real bug* / *bit-rot* / *flaky*,
and park the latter two with tickets rather than fixing them mid-upgrade.

### 0.5 CI

The host already has a **stopped `gitea_act_runner` container** — Gitea Actions
infrastructure is half-present. Preferred: start it, add a workflow that runs
the suite in a throwaway container against `bike_bike_test` on every push.

Alternative: a Compose-based `test` service invoked manually.

Delete `.travis.yml` once CI is green (it references Ruby 2.3.1 / Ubuntu
Trusty and cannot run).

**Exit criteria:** `rake cucumber` green on master in CI; baseline recorded;
test env provably cannot touch prod.

---

## 5. Phase 1 — Ruby / Rails ladder

**Sizing: L. Do not start until Phase 0 exit criteria are met.**

One rung per branch, suite green before the next. Tag before merging.

| # | Rung | Expected code changes |
|---|---|---|
| 1 | Ruby 2.5.9 → 2.6.10, stay on Rails 4.2.8 | Gem native extensions recompile (`pg`, `nokogiri`, `unicorn`) |
| 2 | Rails 4.2.8 → 4.2.11.x (last 4.2 patch) | Deprecation warnings only |
| 3 | Rails 5.0 | `before_filter`/`after_filter` → `before_action`/`after_action` (removed in 5.1; **confirmed present** in `application_controller.rb:8-9`); `redirect_to :back` → `back` fallback; `render text:` → `render plain:` |
| 4 | Rails 5.1 → 5.2 | `config.serve_static_files` → `config.public_file_server.enabled` (**confirmed present** in `config/environments/test.rb`); `update_attributes` → `update`; `uniq` → `distinct` |
| 5 | Rails 6.0 → 6.1, Ruby 2.7 | `belongs_to` required-by-default (audit optional associations); `config.load_defaults` decisions; Zeitwerk autoloading (currently classic) — **largest single risk** |
| 6 | Ruby 3.1+ and Rails 7.0 → 7.2 | Keyword-argument separation in the six custom gems; `pg` ≥ 1.0; Rails 7.1/7.2 config defaults |
| 7 | *(optional)* Rails 8 | Only if rung 6 is stable and boring |

**Before rung 3, run a removal audit** (these APIs are gone in later versions —
grep now, not during the rung):

```
before_filter | after_filter | around_filter
redirect_to :back | render text: | update_attributes
uniq\b (on relations) | serve_static_assets | serve_static_files
whitelist_attributes | attr_accessible | config.static_cache_control
alias_method_chain | .find_by_[a-z_]+\(   (fine, but check for find_all_by_*)
```

**The Zeitwerk rung (5) is the one to schedule slack for.** Classic →
Zeitwerk autoloading breaks on: implicit namespaces, `require` in initializers,
camel-case file mismatches, and gems that autoload from `lib/` their own way —
i.e. exactly what the six custom gems do. Budget a spike to evaluate each gem's
autoload behaviour *before* committing to rung 5.

**Per-rung checklist**

```bash
RAILS_ENV=test rails runner "puts 1"        # boots
rake db:schema:load                          # in bike_bike_test only
bundle exec cucumber --no-profile            # suite green vs baseline
rake assets:precompile                       # assets build
# then deploy to preview-en.bikebike.org and run the §7 smoke list
git tag pre-<rung> && git push
```

---

## 6. Phase 2 — Dependency modernisation

**Sizing: M.** Can overlap late Phase 1 (some are forced by it).

| Gem | Now → | Why / risk |
|---|---|---|
| `pg` | 0.21 → 1.x | Forced by Rails 5+ and modern PostgreSQL; native extension |
| `rack` | 1.6 → 2.x/3.x | Unblocks `sidekiq`; several gems pin `< 2.1` — resolve as a set |
| `sidekiq` | 5.2.8 → 7/8 | Redis API + job semantics changed; audit `perform_async` callers |
| `nokogiri` | 1.12.5 → current | Security; often forced by Rails anyway |
| `factory_girl` | → `factory_bot` | Renamed upstream; the gem already emits a deprecation warning on every run |
| `capybara` | 2.15 → 3.x | Paired with the Cuprite migration in 0.3 |
| `carrierwave` | 1.3 → 3.x | Storage/processing API changes; audit upload paths + `carrierwave-imageoptimizer` |
| `sorcery` | fork → upstream | **Check first** whether `tg90nor`'s Facebook JSON-token branch was merged. If yes, drop the fork; if no, we inherit maintenance of an auth fork — treat as a decision, not a chore |
| `ianfleeton-paypal-express` | 0.8.7 → ? | Verify the PayPal endpoint it calls still exists **before** upgrading — may need replacement rather than upgrade |
| `unicorn` | keep or → puma | Optional; not required by any rung |

**Decision point, not a chore:** the four GitHub-pinned gems
(`lingua_franca`, `marmara`, `bumbleberry`, `to_spreadsheet`) need a
maintainability review *before* rung 3: last commit date, Rails-5+ support,
open issues. `lingua_franca` is the one that can sink the project — if it does
not support modern Rails, the upgrade means forking it (which is acceptable:
fork it under `git.bikeshopi.dev`, same as `bikecollectives_core`).

---

## 7. Phase 3 — Dead infrastructure

- Delete `.travis.yml`; CI from Phase 0.5 replaces it.
- Remove Poltergeist/PhantomJS remnants (done in 0.3).
- `marmara`/CSS-test path: keep only if the CSS test is still wanted.
- Review `bikebike-sidekiq`, `bikebike-redis` service definitions against the
  Sidekiq upgrade.
- Keep Ofelia jobs; re-verify the error-digest job after any path/env change.

---

## 8. Phase 4 — Rollout

1. Deploy each candidate tag to **`preview-en.bikebike.org`** (environment
   already exists — use it, it is what it is for).
2. Smoke list on preview:
   - home, `/about` (all three subdomains), `/conferences`, `/policy`
   - sign-in (incl. the Turnstile widget), registration start → finish
   - workshop create/edit, admin conference CRUD
   - one full outbound email path (confirmation + digest)
   - `rake assets:precompile` output loads with no 404s
3. Promote to production; watch the daily error digest for 48h.
4. Rollback = redeploy the previous tag (volume-based code makes this a
   `git checkout <tag> && rake assets:precompile && restart`).

---

## 9. Open questions (resolve before the relevant rung)

- [ ] Exact Ruby/Rails minimum-version matrix per target release — confirm
      against official release notes, do not trust this doc's table.
- [ ] Does upstream `sorcery` now contain the Facebook JSON-token fix? (Phase 2)
- [ ] Does `ianfleeton-paypal-express` still hit a live PayPal endpoint? (Phase 2)
- [ ] Do `lingua_franca` / `bumbleberry` / `marmara` load cleanly on Rails 5+
      and Zeitwerk? (gate for rung 5)
- [ ] Is Facebook OAuth login still functional? (unchanged since ~2017; may
      already be broken — worth testing *before* the upgrade so it isn't
      blamed on it)
- [ ] Do the three-locale DB translation tables survive the schema migrations,
      or must `lingua_franca:import` be re-run? (Phase 4)
- [ ] Which rung, if any, requires a `db:migrate` against prod data — rehearse
      on a prod copy in preview first.

---

## 10. Appendix — pre-existing issues found (2026-12-23 audit)

Recorded so they are not mistaken for upgrade regressions:

1. **Cucumber suite cannot boot.** `cucumber 7.1.0` (lock) vs
   `cucumber-rails 1.4.0` (gem) — the latter registers `Before('~@javascript')`,
   syntax removed in Cucumber 4.0. Plus `config/cucumber.yml` (2014) uses
   `--tags ~@wip`. Both are dependency rot, not code bugs.
2. **No `config/database.yml`** → `RAILS_ENV=test` resolves to the production
   database, and Cucumber truncates. See §4.1. *This is the highest-priority
   item in this document.*
3. **`.travis.yml` is dead** (Ruby 2.3.1, Ubuntu Trusty, Travis free tier gone).
4. **`gitea_act_runner` container is present but stopped** — CI infrastructure
   half-built.
5. Scratch DB `bike_bike_test` exists (created during the audit, isolated).

---

## 11. Suggested sequencing

| When | What |
|---|---|
| Now | §4.1 test-DB hazard fix (small, standalone, removes a footgun) |
| Next | §4.2–4.5 test harness + CI + baseline (the gating phase) |
| Then | Phase 1 rungs 1–2 (low risk, builds confidence) |
| Then | Phase 1 rungs 3–4 (mechanical API renames) |
| Then | Spike: custom-gem Rails 5+/Zeitwerk compatibility → decide rung 5 shape |
| Then | Phase 1 rungs 5–7, Phase 2 alongside, Phase 3 cleanup, Phase 4 rollout |

If only one thing is done from this document, make it **§4.1** — it is a
production-data hazard that exists today, independent of any upgrade.
