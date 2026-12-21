# `/next-step` Workflow

1. Read `AGENTS.md`, `docs/BUILD_ORDER.md`, and `docs/PROGRESS.md`.
2. Confirm the next incomplete gate in `docs/BUILD_ORDER.md`.
3. Do NOT write Python, React/JS/TS, Rust, or hand-written C++/Kotlin.
4. Implement only the current gate, keeping `backend/` free of Flutter imports and all money in integer paise.
5. Verify:
   - `cd backend && dart format . && dart analyze && dart test`
   - `cd Frontend && dart format . && flutter analyze && flutter test`
6. Update `docs/PROGRESS.md` with exact command outcomes (mark `UNVERIFIED` if SDK is unavailable).
