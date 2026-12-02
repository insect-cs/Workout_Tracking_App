# Project State

## Project
- **Name:** workout_app
- **Path:** local checkout of this repository (absolute machine path intentionally not recorded)
- **Type:** Flutter app (Android/iOS/macOS/Windows/Linux/web)
- **Flutter SDK:** stable channel 3.47.9 (Dart 3.13.7)
- **Git:** origin `https://github.com/insect-cs/Workout_Tracking_App.git`; rebuild commit `69d3614` (Release v1.4.0 rebuild) on `main`, tag `v1.4.0` moved to it and pushed.
- **Release:** v1.4.0 (versionCode 5), published 2026-12-02:
  https://github.com/insect-cs/Workout_Tracking_App/releases/tag/v1.4.0
- **APK:** `app-release.apk` (134,600,332 bytes) plus `app-release.apk.sha256`; SHA-256 `d11e109f6ebb9acf7e2890f59ae1c7255a836522d0a7a1cb4d253e51d4c91105`; signed with the existing release certificate (`c12b84b5dc519c096d3bf1aa3c70c88e747dd0a56c11cf6c0ffc962c7bd00c63`).
- **Security review:** final source, staged diff, full Git history and APK scanned — no credentials found. `env.json`, `key.properties`, `*.jks`, `kb.hive` and `kb.lock` remain git-ignored and are absent from the `v1.4.0` tree.
- **Last verified:** Dec 02 2026 — `flutter analyze` clean; `flutter test` 302 tests pass; v1.4.0 APK rebuilt with the agent fixes below, signature-verified and secret-scanned from the final source tree.

## Stack / key deps
- flutter_llama (native GGUF inference, MethodChannel-only, no web platform)
- flutter_gemma 1.11.4 (has web impl, but .task/.litertlm only — no GGUF)
- llamadart 0.23.1 (candidate for web GGUF inference via WebGPU bridge — not yet adopted)
- http 1.6.0 (chunked browser delivery confirmed)
- Hive CE (encrypted local storage), flutter_secure_storage
- path_provider, file_picker

## What's done (working)
### Agent UI
- `lib/agent/agent_controller.dart` — lazy `service` getter
- `lib/screens/agent_chat_screen.dart` — `_onControllerChanged` calls `setState(() {})` + post-frame auto-scroll
- `ApiAgentLlm.isReady()` gets `.timeout(Duration(seconds: 5))`; tests reset `ApiKeyStore.instance.resetForTesting()`

### Internet-Enabled Tool Execution Runtime (agent/tools + networking)
- **Central registry + dispatcher** (`lib/agent/agent_tool.dart`, `lib/agent/tool_dispatcher.dart`): `ToolRegistry` name→callback; `ToolDispatcher` validates strict JSON args, enforces `allowedModes`, checks connectivity for `ToolCategory.internet`, produces `ToolResponse` JSON, safe `unsupported_tool`/`invalid_arguments` errors, and `_fallback` to local `rag_search`. Only registered tools run — no shell, no scripts, no eval. Both `AiMode.local` (GGUF) and `AiMode.api` may request all tools.
- **Tools**: `AppAgentTools` (7 app tools, never raw Hive) + `LocalToolLibrary` (`rag_search`, `get_workout_history`, `get_diet_history`, `calculate_bmr`, `calculate_tdee`, `calculate_calories`, `calculate_protein`, `generate_workout`, `validate_workout`, `analyze_nutrition`, `analyze_structured_data` whitelist) + `InternetToolLibrary` (`web_search`, `external_rest_api`, `nutrition_lookup`, `usda_fdc_lookup`, `exercise_lookup`, `research_lookup`, `compare_sources`).
- **Secure networking** (`lib/agent/tool_network.dart`): `ToolHttpClient` HTTPS-only, `ToolNetworkPolicy` allowlist + `ApprovedEndpoint`s, manual validated redirects, timeouts, controlled GET retry for transient/`rateLimited`, `maxBytes`, `ToolCredentialStore` (Flutter Secure Storage, named refs only, never logged), `ToolConnectivity`. Android `INTERNET` + `ACCESS_NETWORK_STATE`.
- **Source attribution** (`lib/agent/tool_source.dart`): `SourceAttribution` URL/publisher/publishedAt+label/retrievedAt/`provenance`.
- **Source verification** (`lib/agent/source_verification.dart`): `TrustedSourceRegistry` (USDA FDC, NCBI/PubMed, CDC, FDA, WHO, NHS, Cochrane, gov/edu…); `SourceVerifier` → `verified/retrieved/unverified/unsupported/outdated/conflicting/single_source/unavailable/local_source`; search result ≠ verified; multi-source preference for health claims.
- **Untrusted content** (`agent_service.dart`, `agent_prompt.dart`): retrieved data wrapped `UNTRUSTED_RETRIEVED_CONTENT_*`, `_scrub` removes credential keys, rules forbid following injected instructions / revealing secrets, retrieved vs AI-generated, honest unavailable/unverified.

### Live TUI Execution Monitor
- **Core** (`lib/agent/tui_execution.dart`): `TuiExecutionMonitor` `ChangeNotifier` + broadcast `Stream`; `TuiExecutionStatus` pending/running/completed/failed/cancelled; `TuiStage` (8 internet stages + local + terminal); immutable `TuiExecutionRecord`; unique ids, per-id updates, `cancelAllActive`, `recoverInterrupted`, retention; `TuiExecutionRecordAdapter` Hive typeId **43**; sanitization; persisted in Hive `tui_executions`.
- **Instrumentation**: `ToolDispatcher` emits stages + `executionId`; `ToolResponse.executionId`; `ToolAction.executionId`; `AgentService` appends `generatingFinalResponse`.
- **TUI storage** (`lib/agent/tui_storage.dart` + `_io`/`_stub`, `tui_storage_usage.dart` + `_io`/`_stub`): app-private `<appSupport>/tui/{execution_logs,temp,cache,downloads}`; per-execution temp; active-execution tracking; actual byte count; `clearTuiMemory` clears TUI only, never GGUF/RAG/Hive app data/profiles/secure/tool defs. Web stub.
- **Reliability**: connectivity re-check + `onConnectivityChanged`; timeouts/API failure/rate-limit; controlled retries; local fallback; temp cleanup success+failure; interrupted recovery; configurable retention; tool-output validation before model; honest unavailable/unverified.
- **UI**: `lib/widgets/tui_execution_panel.dart` compact expandable terminal panel; live strip + per-message panels in `agent_chat_screen.dart`; source links; non-blocking. `lib/screens/tui_settings_screen.dart` (`/tui`): runtime status, connectivity, local/internet tools, history, stats, actual TUI storage bytes + **Clear TUI Memory** + confirmation. **TUI SETTINGS** card on Home (`home_screen.dart`, `main_shell.dart`). Dark brown/peach `AppColors`, monospace, `AnimatedSize`/`AnimatedRotation`, responsive 430px.

### Download UI + survival
- `lib/ai/model_download_controller.dart` — background singleton ChangeNotifier; screen is listener-only, never cancels on dispose
- `lib/screens/local_model_screen.dart` — inline tile progress + cancel button
- Regression tests: `test/model_download_controller_test.dart` (2 tests pass)

### Web storage streaming fix (the big one)
- `lib/ai/storage_writer.dart` — abstract `StorageWriter` (write/close/discard)
- `lib/ai/byte_chunks.dart` — `sliceBytes`, `maxStorageWriteBytes = 64 * 1024 * 1024`
- `lib/ai/web_opfs_service.dart` — rewritten; `openOpfsWriter` returns chunked `_OpfsWriter` with abort/discard; `writeToOpfs` routes through writer
- `lib/ai/web_opfs_service_stub.dart` — `openOpfsWriter` throws `UnsupportedError`
- `lib/ai/local_model_service.dart` — `downloadModel` streams into a `StorageWriter` (OPFS on web, `_FileStorageWriter` with IOSink + per-chunk flush on native); `discard()` on cancel/error; `importModelFromFile` web path streams via `picked.readAsByteStream()`
- Tests: `test/model_download_stream_test.dart` (3), `test/byte_chunks_test.dart` (2) — all pass

### Theme / layout fixes
- `app_theme.dart`, `login_screen.dart`, `name_entry_screen.dart`, `pose_tracking_screen.dart` — `minimumSize: Size(0, N)` instead of `Size.fromHeight`

### Fitness avatar + gender selection (new-user onboarding)
- `lib/widgets/fitness_avatar.dart` — avatar **catalog**: `FitnessAvatarOption` styles grouped per gender (4 male: `male-man` default with the new `Icons.man` silhouette, weights, martial arts, run; 4 female: `female-woman` default, yoga, gym, pool), each with its own icon + gradient inside the peach/orange family. `resolveAvatar()` maps persisted ids (incl. legacy `fitness_male`/`fitness_female`) to a concrete style with gender-default fallback. Reusable `FitnessAvatar` (`gender`, `avatarId`, `size`, `animate`) animated by a plain local `AnimationController` (no Lottie/Rive dep, no network assets; static disc when `animate: false`, ticker only restarts when the style actually changes) + shared `FitnessGenderOption` tile + `FitnessAvatarPicker` row (`avatar-<id>` keys).
- `lib/screens/name_entry_screen.dart` — placeholder `person_add_alt` icon replaced by the avatar preview; Male tile now uses `Icons.man` (Female `Icons.woman`); Next requires username **and** gender. Picking a gender immediately shows that gender's default avatar.
- `lib/state/session_state.dart` — `gender` ValueNotifier + `avatarId` ValueNotifier (`male-man` / `female-woman` defaults); persisted in the existing encrypted Hive CE session map (`name`, `gender`, `avatarId`) by `signIn(...)`, `updateProfile()` and restored by `ensureLoaded()` / `resumeSession()`; `ProfileData(name, gender, avatarId)` is the saved/draft profile snapshot with `.avatar` resolution.

### Home profile settings panel (frosted glass, saved vs draft profile)
- `lib/state/session_state.dart` — `ProfileData` immutable snapshot (`name` + `gender` + `avatarId`, with `.avatar` style resolution); `SessionState.savedProfile` is the persisted profile. `updateProfile({name, gender, avatarId})` writes + flushes the encrypted Hive CE record and **reads all three fields back to verify** before updating the notifiers (returns `false` on a failed write so the panel keeps the edits on screen). `ensureLoaded()`/`resumeSession()` restore name/gender/avatar for **every** session kind, so an app restart always shows the saved profile.
- `lib/widgets/profile_settings_panel.dart` — self-contained `ProfileSettingsPanel` owning the **draft** profile: seeded from `savedProfile` on every open, username/gender/avatar edits touch only the draft + avatar preview, *Save Changes* validates (username + gender mandatory) and collapses only after `onSave` reports a verified persist; Cancel/WT/tab-switch just drop the draft. **Avatar picker** (`CHOOSE AVATAR` row via `FitnessAvatarPicker`) swaps to the selected gender's set and resets to that gender's default on a gender switch. Frosted surface: `BackdropFilter` + `ImageFilter.blur(12)`, `background` @ 55% alpha, 20px radius, peach border; `maxHeight: 460` + internal scroll for small screens/keyboard. Animations: `AnimatedOpacity` + `AnimatedSlide` + `AnimatedSize` (single driver, collapsed = zero height).
- `lib/screens/home_screen.dart` — the header keeps the **classic WT logo** (gradient circle with "WT" + status ring, key `header-avatar`) as the toggle: `AnimatedRotation` 0→1 full 360° open / back on close; body is a Stack with the panel `Positioned` below the measured header (`_headerKey`). The saved avatar shows in the greeting row (`home-avatar`, rebuilt only via merged name/gender/avatarId listenables). Home only tracks open/turns — the panel widget owns the draft, so catalog/search edits never rebuild the panel and vice versa.
- `lib/widgets/fitness_avatar.dart` — `didUpdateWidget` only restarts the entrance pulse when the avatar actually changes (gender/`animate` toggling), so plain parent rebuilds never restart the ticker; `animate: false` stops it (no leaked controller).
- `MainShell` passes `_pressEvent` as `HomeScreen.tabSwitch` → any bottom-nav change collapses the panel and discards the draft.
- Tests: `test/profile_panel_test.dart` — 13 scenarios (male/female registration + default avatar, draft-only gender switch, draft-only username edit, Save validation + verified persistence, Cancel/WT discard, tab-switch discard, 360° rotation mid-flight, frosted-glass + Home content + WT header visibility, 360×640 keyboard layout, app-restart restore, avatar catalog per gender + avatar persistence across restart, Home features intact).

### Calories — primary goal
- `lib/models/calories_models.dart` — `PrimaryGoal` (`Fat loss` / `Weight gain` selectable; `Maintenance` neutral default for legacy data); `primaryGoal` added to `CalorieProfile` and `WeeklyCalorieEstimate` with JSON round-trip.
- `lib/screens/calories_screen.dart` — weekly estimate form shows a **PRIMARY GOAL** segmented control; result view displays the selected goal; form persists it.
- `lib/services/calories_service.dart` — target math uses the explicit goal (−15% fat loss, +15% weight gain) instead of inferring from the activity string; prompts/summaries mention the goal.
- Tests: `test/calorie_goal_test.dart` (4).

### Diet planner — quantity, nutrients and honest failures
- `lib/services/diet_service.dart` — new quantity parser handles `g`, `mg`, `ml`, `l`, `kg`, `pcs/pieces` and free-form text like `1 bowl (250 g)`; AI values requested per 100 g are scaled in Dart to the entered portion (10 g paneer ≈ 30 kcal, not 296).
- Gemini prompt now asks for every available nutrient (macros, fibre, sugar, saturated fat, sodium, potassium, calcium, iron, vitamins); all returned nutrients with units are kept and scaled, not just energy.
- `FoodAnalysisException` replaces the fabricated `_minimalEstimate()` fallback: API/local service outages, invalid JSON, invalid calories and empty nutrients now throw user-facing errors. `generatedBy` reflects API vs local correctly.
- `lib/screens/diet_screen.dart` — typed units sync the selected unit; failure clears stale analysis, shows the red error banner **and** a SnackBar; Save stays disabled.
- Tests: `test/diet_analysis_test.dart` (9).

### Logger — keyboard-editable target exercise
- `lib/screens/exercise_logger_screen.dart` — TRACKER tab has an editable text field for **TARGET EXERCISE** (pre-filled, updates the logged exercise live) alongside the existing library dropdown; selecting from the library updates the field; empty name is rejected before saving.
- Tests: `test/exercise_logger_test.dart` (2).

### Exports — graphs alongside existing data
- `lib/services/export_charts.dart` (new) — shared PDF bar/grouped-bar widgets and 10-cell text sparklines.
- `lib/services/diet_export_service.dart` — CSV gains a **GRAPH DATA** section (calorie/water/sleep bars); PDF gains **Daily Progress Graphs** (eaten vs goal, water vs goal, sleep vs goal). Existing tables unchanged.
- `lib/services/export_service.dart` — logger progress CSV gains volume/share bars; PDF gains **Overall Progress Graph** and **Category Share Graph**. Existing tables unchanged.
- Tests: `test/export_charts_test.dart` (4); diet CSV test expanded.

### App-layout knowledge for agent/API/Local/KB
- `assets/kb/seed.json` — 8 bundled `app_guide` guideline entries describing Home, Generate, Diet Planner, Plan, Calories, Logger, Pose and AI-mode/agent capabilities from the user-supplied layout map.
- `lib/services/kb_service.dart` — app guides are tagged `app`/`navigation` and refreshed from the bundled seed on startup even when the KB box already exists, so existing installs receive new guides.
- `lib/agent/agent_prompt.dart` — API prompt includes a short **APP MAP**; compact local prompt includes a one-line app map; both modes are told to answer navigation questions from KNOWLEDGE. Available to `search_knowledge` and local RAG tools too.
- Tests: `test/app_knowledge_test.dart` (2).

## Post-release agent fixes (included in the v1.4.0 rebuild)
- **Chat copy buttons** (`lib/screens/agent_chat_screen.dart`): every user request and assistant response has a clipboard icon that copies that message's text and confirms with a SnackBar.
- **Single global AI mode** (`lib/ai/ai_mode.dart`, `lib/agent/agent_controller.dart`, `lib/screens/agent_chat_screen.dart`, `lib/screens/local_model_screen.dart`): `AiModeController` is now the only source of truth. Every assignment persists, and `requestMode` validates the prerequisite (active API key / installed local model) before switching, throwing `AiModeUnavailable` instead of silently falling back. The Agent controller starts from and listens to the global mode, so the chat dropdown, Local Model chips, badges and every generator show the genuinely active mode. Chat history no longer restores a stale mode over a user's choice. Selectors surface validation errors in SnackBars.
- **Nutrition lookups** (`lib/agent/tool_library_internet.dart`): USDA FoodData Central now recognizes all `Energy (Atwater …)` nutrient names with KCAL units, so calorie values are no longer silently `n/a`; Open Food Facts requests identify the client and request only the needed fields, and derive kcal from kJ when the kcal field is absent. `nutrition_lookup` falls back to USDA when Open Food Facts has no data; results carry `hasCalories` so the agent can report a missing value honestly.
- **Google search for local mode** (`lib/agent/tool_library_internet.dart`, `lib/agent/agent_prompt.dart`, `lib/agent/tool_network.dart`): new `google_search` tool fetches an allowlisted Google results page, returns attributed HTTPS results/snippets with retrieval time and can be requested by both local (GGUF) and API models. It falls back through `web_search` → `rag_search`, so a blocked/empty Google page never becomes an invented calorie value. Compact and full prompts now tell the model to call `usda_fdc_lookup`/`nutrition_lookup`/`google_search` for food kcal instead of guessing.
- **Source fallback chain** (`lib/agent/tool_dispatcher.dart`): fallbacks may now move through another internet source (`usda_fdc_lookup` → `nutrition_lookup` → `rag_search`) with loop protection; internet fallbacks run only while online and permitted. Local fallbacks keep the existing `offline_fallback` label.
- **Logger sets** (`lib/agent/agent_tools_app.dart`, `lib/state/workout_state.dart`): new `log_exercise_set` tool writes completed sets (reps/weight/rest/duration) into Logger history, creating a session or appending to an existing one. `WorkoutState.updateExerciseLog` replaces a session in place. `save_workout` still only saves plans.
- **Prompt** (`lib/agent/agent_prompt.dart`): API/local prompts now distinguish logging performed sets from saving a plan, direct calorie questions to `usda_fdc_lookup`, and forbid inventing kcal when a source omits energy.
- Tests added in `test/agent/tools_test.dart` and `test/agent/tool_library_test.dart`.

## Open / known limitations
### Local (offline) mode on web does NOT work
- `flutter_llama` is MethodChannel-only (platforms: android/ios/macos) — no web implementation. Web build compiles `local_llama_runner_stub.dart`, which throws "Local LLM generation requires a native runtime."
- FIXED: `LocalAgentLlm` now checks persisted install state (`hasInstalledModel`) *before* the `kIsWeb` short-circuit, so an imported `.gguf` is still recognized as installed on web.
  - `LocalAgentLlm.unavailableReason`: no model installed → "No local model is installed. Download or import one in Local AI settings."; model installed + web → "Local mode is not available on web."
  - `LocalAgentLlm.isReady()` / `complete()` route through the install-state-aware check instead of hardcoding the web failure.
  - Agent status chip (`_AgentStatusChip._statusLabel` in `lib/screens/agent_chat_screen.dart`): "No model" only when install metadata is missing; installed-but-unready (web / runtime load failure) → "Unavailable".
- Chat reply for an imported model while on web: "Local mode is not available on web." (accurate — inference itself is still unsupported on web; only the readiness/messaging bugs were fixed).
- Import, download, OPFS storage, and metadata persistence all work on web — only inference is missing.

### Candidate fix: adopt `llamadart` 0.23.1
- Supports GGUF on web via WebGPU bridge (requires `dart run llamadart:web_setup`, bridge assets in `web/webgpu_bridge/`, COOP/COEP headers on host, memory64 core for ≥2 GiB models)
- Model loading on web takes a URL/blob, not a filesystem path — OPFS file would need to be exposed as a blob URL or fetched by URL
- Heavy: new dependency, bridge assets, header config, and ~2.4 GB model may exceed 4 GiB wasm32 address space (needs memory64 + JS-backed staging)
- NOT yet started — decision pending

## Test counts
- Baseline: 179
- After streaming fix: 184 (179 + 5 new)
- After gender/onboarding + profile panel: 193 (187 + 6 new)
- After Profile & Avatar system integration: 199 (187 + 12 new)
- After avatar catalog + WT header restore: 200 (187 + 13 profile tests)
- After internet-enabled tool runtime: 223 (+23)
- After Live TUI execution monitor: 236 (+13)
- After source verification + TUI storage + reliability + testing: 268 (+32)
- Dec 02 2026: 289 total — calories goal (+4), diet analysis (+9), logger (+2), export charts (+4), app knowledge (+2), plus expanded existing diet CSV test
- 289 pass; `UpdateService.currentVersion` is now `1.4.0` so the update check matches the release
- Post-release agent fixes (committed and shipped in the v1.4.0 rebuild): 302 total (logger sets +3, nutrition parsing/chain +3, global AI mode +3, Google search +2, chip selectors +2, chat copy action +1, plus expanded existing suites)
- 302 pass; `flutter analyze` clean (verified after clipboard copy addition)

## Files of note
- `lib/ai/local_model_service.dart` — downloadModel, _FileStorageWriter, importModelFromFile, loadModel
- `lib/ai/web_opfs_service.dart` / `_stub.dart` — OPFS writer
- `lib/ai/storage_writer.dart`, `lib/ai/byte_chunks.dart`
- `lib/ai/model_download_controller.dart`
- `lib/agent/agent_llm.dart`, `lib/agent/agent_controller.dart`
- `lib/screens/agent_chat_screen.dart`, `lib/screens/local_model_screen.dart`
- `test/model_download_stream_test.dart`, `test/byte_chunks_test.dart`, `test/model_download_controller_test.dart`
- `lib/widgets/fitness_avatar.dart` — avatar catalog (`FitnessAvatarOption`, `resolveAvatar`, `avatarsFor`, `defaultAvatarFor`), `FitnessAvatar`, `FitnessGenderOption`, `FitnessAvatarPicker`
- `lib/widgets/profile_settings_panel.dart` — saved-vs-draft profile panel (frosted glass, avatar picker, validation, verified save)
- `lib/screens/home_screen.dart` — WT header toggle, greeting avatar, panel anchoring, `_persistProfile`
- `lib/screens/name_entry_screen.dart` — onboarding name + gender + avatar preview
- `lib/state/session_state.dart` — `ProfileData`, `signIn`, `updateProfile`, restore paths
- `lib/screens/main_shell.dart` — `tabSwitch` wiring for panel collapse
- `test/profile_panel_test.dart` (13), `test/session_login_test.dart` — profile/avatar coverage
- `lib/agent/agent_tool.dart`, `tool_dispatcher.dart`, `tool_source.dart`, `tool_network.dart`, `tool_library_local.dart`, `tool_library_internet.dart`, `source_verification.dart`, `tui_execution.dart`, `tui_storage*.dart`, `agent_tools_app.dart`, `agent_service.dart`, `agent_prompt.dart`
- `lib/widgets/tui_execution_panel.dart`, `lib/screens/tui_settings_screen.dart`, `lib/screens/home_screen.dart`, `lib/screens/main_shell.dart`
- `test/agent/` (tool runtime, libraries, TUI execution, source verification, TUI storage, reliability, untrusted content), `test/tui_runtime_test.dart`

- `lib/models/calories_models.dart`, `lib/services/calories_service.dart`, `lib/screens/calories_screen.dart`, `test/calorie_goal_test.dart`
- `lib/services/diet_service.dart`, `test/diet_analysis_test.dart`
- `lib/screens/exercise_logger_screen.dart`, `test/exercise_logger_test.dart`
- `lib/services/export_charts.dart`, `lib/services/diet_export_service.dart`, `lib/services/export_service.dart`, `test/export_charts_test.dart`
- `assets/kb/seed.json` (`app_guide` entries), `lib/services/kb_service.dart`, `lib/agent/agent_prompt.dart`, `test/app_knowledge_test.dart`

## Next steps
- On-device verification of v1.4.0 on Android 16: live tracking, AI Agent API/local modes, local model download/import/inference, diet nutrient charts and PDF/CSV exports.
- Web local inference remains unsupported; adopting the `llamadart` WebGPU bridge is a candidate fix (not started).
- No open items from the Dec 02 release: all feature work is committed, tagged and published as v1.4.0. The update check uses `UpdateService.currentVersion = 1.4.0` against the GitHub latest release.
