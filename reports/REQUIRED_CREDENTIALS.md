# Required credentials (tracked in orchestrator/blockers.json)

- **B01 OpenAI API key (realtime voice)** — env: OPENAI_API_KEY; blocks: F02, F09, F08; sandbox: typed provider interface + labeled sandbox adapter only
- **B02 OpenRouter API key (text/vision)** — env: OPENROUTER_API_KEY; blocks: F10, F11, F15, F29, F31, F34, F45; sandbox: deterministic planning paths work without it; LLM explanations disabled
- **B03 RevenueCat + App Store/Play products** — env: REVENUECAT_WEBHOOK_SECRET; blocks: F47; sandbox: entitlements service with source=sandbox
- **B04 Stripe account (eligible web billing)** — env: STRIPE_WEBHOOK_SECRET; blocks: F47; sandbox: signature-verified webhook tests with test fixtures only
- **B05 FCM / APNs credentials** — env: FCM_SERVICE_ACCOUNT_JSON; blocks: F44; sandbox: local notification scheduling only
- **B06 Apple Developer / Google Play accounts, signing keys** — env: ; blocks: release; sandbox: none

Other open blockers (licensed media, validation data, devices, legal) are in orchestrator/blockers.json.
