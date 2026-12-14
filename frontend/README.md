# Demandly Frontend

Flutter frontend for Demandly: retailer app (Android/iOS) and brand/admin web workspaces.

## Run

```bash
cd frontend
flutter pub get
flutter run --dart-define=API_MODE=mock
```

Use the real API only after the backend is deployed and configured:

```bash
flutter run -d chrome \
  --dart-define=API_MODE=real \
  --dart-define=API_BASE_URL=https://YOUR_API_HOST/api/v1
```

## Brand workspace

Brand accounts now open `BrandWorkspaceScreen`. Each brand module has its own screen file under `lib/features/brand/screens/` and uses the shared `BrandRepository`.

- Document metadata, product catalog add/edit, batch QR labels
- Dashboard, stock-by-pincode, sell-through, demand heatmap, weekly report
- Promotions, age price rules, trial-pack launches, returns
- Wallet, read-only payout/settlement history, gated invoices
- Report export request/CSV preview and API key development UI

The backend OpenAPI currently documents brand dashboard, product list/create, batch create, wallet and settlement reads. Missing full-contract routes are mock-only in `API_MODE=mock`; in real mode they report `NOT_AVAILABLE`. See `STATUS.md` for the exact endpoint gaps and unfinished file workflows.

## Feature flags

Invoices remain hidden by default:

```bash
flutter run --dart-define=FEATURE_EINVOICING=true
```

Enabling the flag does not replace legal/CA approval or the missing backend invoice endpoints. Retailer finance and admin risk pool remain separately gated.

## Tests

```bash
flutter test
```

New brand tests cover translation completeness and mock product/batch idempotency. Run the full test suite and all target builds before release. Current SDK/toolchain verification is recorded in `STATUS.md`.
