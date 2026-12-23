# AGENTS.md

<!-- 新プロジェクト用テンプレート: プロジェクト開始時に TODO 箇所を埋め、不要な項目は削る -->

## Project & Domain
<!-- TODO: このアプリが何をするものか 1〜2 行で書く -->
<!-- TODO: コードから読み取れない業務ルール・固有の用語・前提条件を書く -->
<!-- TODO: 詳細な仕様書があればリンクだけ置く（例: 認証フローは `docs/auth.md` を参照） -->

## Tech Stack & Preferences

基本構成は `backend/`（Python）と `frontend/`（Vue + TypeScript）のモノレポ構成。

### Backend (`backend/`)
- **構成**: Python (`uv`) / FastAPI / SQLAlchemy / Alembic / Pydantic v2 / PostgreSQL
- **品質ツール**: Ruff（lint・format）、`ty`（型チェック）、`pytest`
- Python の依存管理・コマンド実行は `uv` に統一する（`pip` を直接使わない）。

### Frontend (`frontend/`)
- **構成**: TypeScript / Vue（`<script setup lang="ts">` の Composition API に統一）/ Tailwind CSS / Pinia / Vue Router
- **ツールチェーン**: **Vite+ (`vp`)** に統一する。ESLint / Prettier は別途入れず、Vite+ 標準の `vp check`（Oxlint + Oxfmt + 型チェック）を使う。
- 開発時は **Vite 開発サーバー（`vp dev`）** を使い、フロントエンドからの API リクエストは `vite.config.ts` の `server.proxy` で FastAPI へプロキシする前提とする（開発用の CORS 許可や、ビルド済みファイルの静的配信・簡易サーバーでの代用はしない）。

### Database & Dev Container
- PostgreSQL は Docker Compose の `db` サービスで起動する（コンテナ内からのホスト名は `localhost` ではなく `db:5432`、ローカル既定は `postgres` / `postgres` / DB名 `dev`）。
- 外部 CLI やシステムツールを追加する前に `.devcontainer/Dockerfile` を確認する。

## Commands

### Backend (`backend/` で実行)
- 依存同期 / 追加: `uv sync` / `uv add <pkg>`
- テスト（単体ファイル）: `uv run pytest tests/path/to/test_file.py`
- Lint / Format / 型チェック: `uv run ruff check --fix . && uv run ruff format . && uv run ty check`
- マイグレーション適用: `uv run alembic upgrade head`

### Frontend (`frontend/` で実行)
- 依存同期 / 追加: `vp install` / `vp add <pkg>`
- 開発サーバー / ビルド: `vp dev` / `vp build`
- テスト（単体ファイル）: `vp test path/to/file.test.ts`
- Lint / Format / 型チェック一括: `vp check`（自動修正: `vp check --fix`）

## Boundaries & Gotchas
- マイグレーションや自動生成ファイルは原則手動で書き換えず、対応コマンドで生成する。
<!-- TODO: 触ってはいけない領域や、AI が同じミスを 2 回した落とし穴だけここに追記する -->

## Working Style
- ユーザーからの「〜したい」「〜するつもり」などの相談・方向性共有を、実行指示と混同しない。
- 設計判断（DB設計・ライブラリ選定・アーキテクチャ変更）や破壊的操作（`git push --force`、`git reset --hard`、ブランチ削除、DB drop / マイグレーション実行、大規模削除）は独断で進めず、必ず事前に確認する。
