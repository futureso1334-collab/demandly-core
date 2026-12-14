# Demandly Frontend — Brand role continuation

Updated: 2026-12-10
Source carried forward: `Demandly_Frontend_Complete_Continuation.zip`.

## Scope and preservation

- Continued from the complete continuation ZIP and preserved the existing `/frontend` tree, including Part 1, retailer Part 2, auth, theme, logo assets, translations, shared API client, offline sale logic, and the other role workspaces.
- Work in this continuation is restricted to the BRAND role, its shared brand-only repository/helpers, brand mock API behavior, brand translations/tests, and the signed-in landing dispatch that routes brand accounts to the new brand workspace.
- Other roles were not expanded in this continuation. Their prior generic `role_portal.dart` baseline remains and is not represented as finished.
- The brand role no longer opens `RolePortalScreen`. It opens `BrandWorkspaceScreen`; every brand module has a dedicated screen source file under `lib/features/brand/screens/`.

## Brand screens added

| Screen file | Screen-specific data / forms / actions | API state |
|---|---|---|
| `brand_dashboard_screen.dart` | Stocked units, 7-day sold units, by-product and by-pincode metrics | `GET /brand/dashboard` (OpenAPI) |
| `brand_documents_screen.dart` | Add document type, document reference and optional secure URL; document status list | Mock; document endpoint absent from OpenAPI |
| `brand_catalog_screen.dart` | Product list; add and edit forms; SKU, name, MRP paise, retailer margin, platform fee and image URL; cursor load-more | `GET/POST /products` (OpenAPI); edit is mock-only because `PATCH /products/{id}` is absent from OpenAPI |
| `brand_batches_screen.dart` | Product ID, batch number, manufacture/expiry dates, quantity; idempotent batch create; QR label rendering and copy | `POST /products/{id}/batches` (OpenAPI, `Idempotency-Key` reused on retry); QR rendering uses `qr_flutter` |
| `brand_stock_map_screen.dart` | Stock units and retailer counts grouped by pincode | Mock; no stock-map endpoint specified |
| `brand_sell_through_screen.dart` | 7-day dispatched/sold totals and product sell-through bars | Mock; `/insights/sell-through` absent from OpenAPI |
| `brand_heatmap_screen.dart` | Pincode demand/stock signals | Mock; `/insights/heatmap` absent from OpenAPI; currently a pincode signal list, not a geographic map |
| `brand_weekly_report_screen.dart` | Weekly sales, units, returns and top product/pincode summary | Mock; `/insights/weekly` absent from OpenAPI |
| `brand_promotions_screen.dart` | Fixed paise amount, start/end dates, non-stacking promotion creation and history | Mock; `/promotions` absent from OpenAPI |
| `brand_price_rules_screen.dart` | Age threshold and markdown percentage form; saved rules | Mock; `/price-rules` absent from OpenAPI |
| `brand_launches_screen.dart` | Create and list trial-pack products using `is_trial_pack=true` | `GET/POST /products` (OpenAPI); client filters trial packs from catalog |
| `brand_returns_screen.dart` | QR code and contract reason-code selector (`damaged`, `expired`, `wrong_product`, `low_demand`); return register | Mock; `/returns` absent from OpenAPI |
| `brand_wallet_screen.dart` | Brand balance, payable amount and wallet entries; cursor load-more | `GET /wallet` (OpenAPI) |
| `brand_payouts_screen.dart` | Read-only settlement/payout history; cursor load-more | `GET /settlements` (OpenAPI); brand payout initiation is not defined |
| `brand_invoices_screen.dart` | Invoice register view | Hidden unless `FEATURE_EINVOICING=true`; endpoint absent from OpenAPI, mock-only in mock mode |
| `brand_exports_screen.dart` | Report type/date range, export request, export history and copyable CSV preview | Mock; `POST /exports` absent from OpenAPI; no downloadable CSV file generated |
| `brand_api_keys_screen.dart` | API key label, key list, mock one-time key display and local mock revoke | Mock; `/api-keys` absent from OpenAPI; revocation endpoint is not specified |

Shared brand-only files:
- `lib/features/brand/data/brand_repository.dart`
- `lib/features/brand/screens/brand_screen_common.dart`
- `lib/features/brand/screens/brand_workspace_screen.dart`

## API contract behavior

- The supplied `backend/openapi.yaml` was inspected directly.
- Real mode sends brand requests only for documented paths: `GET /brand/dashboard`, `GET/POST /products`, `POST /products/{id}/batches`, `GET /wallet`, and `GET /settlements`.
- For a brand route absent from OpenAPI, real mode returns an explicit `NOT_AVAILABLE` error instead of silently calling an invented endpoint or presenting mock data as production data.
- In `API_MODE=mock`, missing endpoints use local/mock data. The mock repository is isolated from real mode.
- Batch creation uses the shared idempotency manager and sends `Idempotency-Key`. The action identifier remains stable while a failed action is retried.
- Product money fields are integer paise. Catalog validation enforces integer MRP and `retailer_margin_bps + platform_fee_bps <= 10000`.
- Promotions use fixed integer paise values and set `stackable=false`.
- Brand wallet and payouts are read-only. The frontend does not invent a brand payout initiation flow.

## OpenAPI gaps / mock-only endpoints

The following full-contract routes are not present in the supplied `backend/openapi.yaml`. They are mock-backed in development and deliberately unavailable in real mode until the backend publishes and implements them:

- Documents: `GET/POST /brand/documents`; file upload `POST /uploads` is not implemented by the current frontend transport. Current document form stores document type/reference and an optional secure URL; it does not upload a file.
- Product edit: `PATCH /products/{id}` appears in the full contract but is absent from the supplied OpenAPI. It works only in the development mock.
- Stock map: no route is named in the full contract or OpenAPI for the brand stock map.
- Insights: `GET /insights/sell-through`, `GET /insights/heatmap`, `GET /insights/weekly` are in the full contract but absent from OpenAPI.
- Promotions and price rules: `GET/POST /promotions`, `GET/POST /price-rules` are in the full contract but absent from OpenAPI.
- Returns: `GET/POST /returns` is in the full contract but absent from OpenAPI.
- Invoices: `GET/POST /invoices` is in the full contract but absent from OpenAPI. The UI remains hidden by default behind `FEATURE_EINVOICING=false`.
- Exports: `POST /exports` is in the full contract but absent from OpenAPI.
- API keys: `/api-keys` is in the full contract but absent from OpenAPI. A revoke endpoint/action schema is not specified; revoke is therefore local mock behavior only.
- Brand payout initiation is not specified. Only the documented brand `GET /wallet` and `GET /settlements` read operations are implemented.

## Explicitly incomplete (not marked done)

- Brand document binary upload and file selection are not implemented; only metadata and optional HTTPS URL entry are available.
- QR labels render as QR images and can be copied individually. PDF label-sheet generation, printing, and downloadable label files are not implemented.
- Stock map and pincode heatmap currently render pincode summaries, not an interactive geographic map.
- Export request/history is mock-backed; CSV output is a small copyable preview, not a real generated/downloaded report file.
- API-key creation/listing and revoke are mock-only; no real key lifecycle or secure secret persistence is implemented.
- Invoices are hidden by default; enabling the flag does not create a production invoicing integration. Backend endpoint and legal/CA approval remain prerequisites.
- Insights, promotions, price rules and returns remain mock-only until backend OpenAPI and implementations are available.
- Product edit follows the full contract path but is not a documented OpenAPI operation; real mode refuses it.
- Cursor load-more is wired for catalog, wallet and settlement lists when the server supplies `next_cursor`. Mock lists currently return no next cursor.
- No other role was advanced. Admin, partner, rider and customer still use the earlier generic role workspace baseline and require their own screen-by-screen implementation.

## Localization and design

- New brand screen labels, form labels, validation messages, empty states and offline messages were added to `assets/i18n/en.json`, `hi.json`, and `te.json`.
- Brand translation key parity was checked across all three files.
- Existing Demandly design tokens, logo, Poppins/Inter typography, colors, card radius and button styling are reused.
- Invoices are hidden by default. Feature flag: `--dart-define=FEATURE_EINVOICING=true`.

## Tests and verification

Added tests:
- `test/brand_localization_test.dart`: brand translation key parity/non-empty checks.
- `test/brand_mock_api_test.dart`: brand auth, product creation and idempotent batch retry behavior.

Checks performed in this continuation:
- All three translation JSON files parse.
- Exact translation key parity: passed; 413 keys in each language.
- Every literal brand translation key referenced in brand screen files exists in English/Hindi/Telugu (dynamic key families were checked separately): passed.
- Supplied backend OpenAPI YAML parses; brand endpoint mapping was checked against it.
- Dedicated brand screen source files: 17 present; relative Dart imports checked for existence.
- ZIP integrity: checked after packaging (see delivery report).

Not run:
- `flutter pub get` (Flutter/Dart SDK unavailable; `qr_flutter` dependency resolution not verified).
- `dart format`, `flutter analyze`, `flutter test`.
- Android, iOS or Flutter web builds.
- Browser/device visual QA, camera/printing QA, or live backend integration tests.

Do not claim the brand role is production-complete until the explicitly incomplete items and backend gaps above are resolved and tested.

## Review fixes (not compiled or run)
- Fixed a stray quote (`'...body`) in 8 brand screens and two missing `)` in retailer_shell.dart. Each would have stopped the build.
- Exports now build CSV from /brand/dashboard and /wallet data (copy to clipboard). Removed: date range, returns export and mock export history.
- Still open in brand: file download, geographic map, document upload, endpoints missing from OpenAPI.
- Only a bracket/quote scan was run. Flutter analyze and tests were not.

## v3 fixes (not compiled or run)
- Telugu/Hindi red screen: added flutter_localizations delegates in app.dart.
- Tagline always English. OTP demo hint removed. Detail popups are centered dialogs.
- New real Profile and Settings screens (language, sign out) for all roles.
- Fake "Sample record" data removed: empty modules show an honest empty state; detail dialog shows labeled, formatted fields.
- Still open: admin, partner, rider, customer need real screens and a live backend; translation audit; maps.
