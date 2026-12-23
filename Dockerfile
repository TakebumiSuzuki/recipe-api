# node は、(apt-get ではなく) Node.js 公式サイトが配布するインストーラーを使った時のように、
# ファイルは /usr/local/ 以下に散在(/bin, /lib, /share など)している。ちなみに、
# 専属パッケージ管理ツールの apt-get を使うと /usr/ 内にインストールされる。
# また、/usr は "Unix System Resources" の略で、プログラム・ライブラリ・ドキュメント類を置くディレクトリ。
FROM node:26-trixie

# --no-install-recommends は推奨パッケージ(必須ではないが慣習的に一緒に入るもの)はインストールしない。
# apt-get でインストールしたプログラムは、ほぼ /usr/ 配下（bin, lib, share に分散）に配置される。
# /usr/ は、root所有で 755 (rwxr-xr-x)、全ユーザーで読み取りと実行が可能。
# そして、ここには、実行バイナリ (/usr/bin)、共有ライブラリ (/usr/lib)、アーキ非依存のデータ
# (/usr/share: フォント・ドキュメント・ロケール等)、開発用ヘッダ (/usr/include) などが配置される。
# apt-get で入ったコマンド（例: git, jq など）は、典型的に 755 (rwxr-xr-x) で配置されます
RUN apt-get update && apt-get install -y --no-install-recommends \
    sudo \
    procps \
    less \
    jq \
    bash-completion \
    nano \
    bubblewrap \
    socat \
    postgresql-client \
    && rm -rf /var/lib/apt/lists/*

# /home/node/.local/bin は uv / Antigravity / Claude Code / Codex などのネイティブ CLI や、
# 将来的に uv tool install 等を使ったときの実行コマンド配置先として PATH に通している。
# /home/node/.vite-plus/bin は Vite+ (vp) の配置先（VP_HOME で単一レイアウトに固定し、
# .bashrc がホスト側ファイルで上書きマウントされても PATH が消えないよう ENV で設定する）。
# ちなみに、このように Dockerfile の中で ENV として設定した変数は、イメージ(config の Config.Env)に焼き込まれる。
# ランタイム(dockerd/containerd)は、コンテナ起動時の PID 1 (即時スリープ状態になる)だけでなく、
# 後から docker exec で入ってくるプロセス(VS Code Server やターミナル等)にも、同じ Config.Env を適用する。
# そこから生まれる子プロセス(シェル・npm・python 等)は fork/exec の継承で受け継ぐ。
ENV VP_HOME=/home/node/.vite-plus \
    PATH="/home/node/.local/bin:/home/node/.vite-plus/bin:${PATH}" \
    SHELL=/bin/bash

# node グループに sudo 権限を付与
# まず、/etc/sudoers.d/ は apt-get で sudo を入れると自動で作られる。そして、
# /etc/sudoers.d/node という新しい設定ファイルを作り、そこに node ALL=(ALL) NOPASSWD:ALL を書き込む。
# chmod 0440 で、そのファイルを「管理者以外は書き換えもできない厳重な状態」にする
# nodeユーザーだけは特別に、パスワードなしでsudoを使えるようにしてあげる
# 000とはせず440としているのは、慣習的にsudoersファイルは440であるため。
# 実際には、000にしてもroot以外は読めないため機能的には問題ない。
RUN echo "node ALL=(ALL) NOPASSWD:ALL" >> /etc/sudoers.d/node \
    && chmod 0440 /etc/sudoers.d/node

# named volume のマウントポイントを事前作成しておく。
# 空の named volume が初回マウントされる際、Docker は image 側ディレクトリの
# 所有者・権限を継承するため、ここで node 所有にしておかないとボリュームが
# root 所有になって書き込めなくなる。
#   /home/node/.claude   ← claude-state ボリュームのマウント先
#   /home/node/.gemini   ← agy-state ボリュームのマウント先
#   /commandhistory      ← command-history ボリューム (.bash_history 用)
RUN mkdir -p /commandhistory /home/node/.claude /home/node/.gemini \
    && chown -R node:node /commandhistory /home/node/.claude /home/node/.gemini

# Claude Code の全状態 (.claude/ 配下 + .claude.json) を /home/node/.claude に集約。
# 未指定だと .claude.json だけホーム直下に置かれてボリューム外に漏れるため、ここで明示して
# claude-state ボリューム 1 個で auth・設定・履歴の永続化が完結するようにする。
ENV CLAUDE_CONFIG_DIR=/home/node/.claude

# ── Playwright / @playwright/cli 用のブラウザ環境（root 側で準備する部分）──
# ブラウザ本体（Chromium）の保存先を /opt 配下に固定する。Playwright のブラウザは npm 依存でも
# apt でもなく、専用ダウンローダが PLAYWRIGHT_BROWSERS_PATH のキャッシュに取得する仕組み。
# デフォルトは ~/.cache/ms-playwright（= /home/node/.cache）だが、そこは named volume のマウント
# 対象になり得て、ビルド時に入れたブラウザが起動時に隠れる恐れがあるため、/opt に逃がす。
# この環境変数はインストール先であると同時に「実行時にブラウザを探す場所」にもなる（公式仕様）。
ENV PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright

# @playwright/cli（コマンド名 playwright-cli）は AI エージェント向けの対話的ブラウザ操作 CLI。
# デーモンが常駐してブラウザを開いたまま保持し、snapshot で画面状態を見ながら click/fill 等を
# 継続できる（単発 CLI と違い 1 コマンドごとに閉じない）。スナップショットをディスクに保存する
# ため MCP 版よりトークン効率が良い。
# コマンド配置先: /usr/local/bin/playwright-cli
# パッケージ本体: /usr/local/lib/node_modules/@playwright/cli
RUN npm install -g @playwright/cli@latest

# ブラウザ本体は後段で node ユーザーが @playwright/cli 純正コマンドでダウンロードするため、保存先
# ディレクトリを先に作って node 所有にしておく（/opt は root 所有 755 のままだと node が書けない）。
# 一方、ブラウザ起動に必須の OS 共有ライブラリ（libnss3 等）の導入は apt = root 権限が要るので、
# まだ root のこの段階で済ませておく。install-deps は「ブラウザ用の apt 依存だけ」をまとめて入れる
# 標準コマンドで、Chromium のリビジョンには依存しない（ので最新の playwright を npx で借りてよい）。
# 末尾で apt キャッシュを掃除し、上段の apt-get と同様にイメージの肥大化を防ぐ。
RUN mkdir -p /opt/ms-playwright \
    && chown -R node:node /opt/ms-playwright \
    && npx -y playwright install-deps chromium \
    && rm -rf /var/lib/apt/lists/*

# コンテナが起動した時のメインプロセス(pid1)を実行する人
USER node

# ── ネイティブ CLI の直接インストール（すべて node ユーザー所有で自己更新可能）──

# uv (コマンド名: uv, uvx)
#   コマンド配置先・実体: /home/node/.local/bin/uv, /home/node/.local/bin/uvx (単一バイナリ)
#   更新用メタデータ    : /home/node/.config/uv/uv-receipt.json
#   ※ UV_NO_MODIFY_PATH=1 で .bashrc 等の自動編集を抑止（PATH は上の ENV で設定済み）。
#   ※ 起動後に `uv self update` でコンテナ再ビルドなしに最新版へ更新可能。
RUN curl -LsSf https://astral.sh/uv/install.sh | UV_NO_MODIFY_PATH=1 sh

# Vite+ (コマンド名: vp)
#   コマンド配置先・実体: /home/node/.vite-plus/bin/vp（上の ENV VP_HOME で配置先を固定）
#   ※ VP_NODE_MANAGER=no で対話プロンプトを抑止しつつ、Node.js 本体はベースイメージ
#      (node:26-trixie) のものをそのまま使う（重複ダウンロード・shim 干渉を防ぐ）。
#   ※ 起動後に `vp upgrade` でコンテナ再ビルドなしに最新版へ更新可能。
RUN curl -fsSL https://vite.plus | VP_NODE_MANAGER=no bash && vp --version

# Antigravity CLI (コマンド名: agy)
#   コマンド配置先・実体: /home/node/.local/bin/agy (単一バイナリ)
RUN curl -fsSL https://antigravity.google/cli/install.sh | bash

# Claude Code (コマンド名: claude)
#   コマンド配置先: /home/node/.local/bin/claude (シンボリックリンク)
#   実体の保存先  : /home/node/.local/share/claude/
#   ※ /home/node/.claude への named volume マウントとは衝突しない。
#   ※ ネイティブ版は Linux サンドボックス用の seccomp フィルタも内蔵している。
RUN curl -fsSL https://claude.ai/install.sh | bash

# Codex CLI (コマンド名: codex)
#   コマンド配置先: /home/node/.local/bin/codex
#   実体の保存先  : /home/node/.codex/packages/standalone/
#   ※ 将来 /home/node/.codex を丸ごと named volume にマウントする場合は、
#      バイナリ本体ごとボリューム側に乗る点に注意。
RUN curl -fsSL https://chatgpt.com/codex/install.sh | sh

# @playwright/cli が要求する「正確なリビジョン」の Chromium 本体を、CLI 純正コマンドで取得する。
# ここを npx playwright install で代用すると最新版が入る一方、@playwright/cli が内包する
# playwright-core の要求リビジョンとずれ、起動時に「Browser is not installed」になるため不可。
# OS 依存ライブラリは上の root 段階で導入済みなので --with-deps は付けない。保存先は上で node
# 所有にした PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright のため、node のまま sudo 不要で書ける。
# なお @playwright/cli のデフォルトブラウザは chrome チャンネル（実物 Chrome）であり、同梱 Chromium を
# 使うには実行側で browserName=chromium の指定が要る（リポジトリ直下の .playwright/cli.config.json
# で既定化済み。workspace 内から実行すれば自動適用される）。
# 注: devcontainer はヘッドレス運用が前提のため、(またイメージサイズも抑えたいため) Chromium を使用する。
# --only-shell でフル Chromium(約624MB)を省き、ヘッドレスシェル(約334MB)だけ入れてイメージを縮小する。
# 代償としてヘッド付き(--headed)操作と channel='chromium'（新ヘッドレスモード）は使えなくなる。
# それらが必要になったら --only-shell を外す。
RUN playwright-cli install-browser chromium --only-shell