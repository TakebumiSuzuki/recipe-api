# Dockerボリュームの名前はどう決まるか

## 結論

- **Docker単体**では、ボリューム名は「付けた名前がそのまま」。接頭辞のような概念は一切ない。名前を省略すると**ランダムな名前**が付く（匿名ボリューム）。
- **Docker Compose**は、`volumes:` に書いたキー名の頭に**プロジェクト名を接頭辞として足す**。`claude-state` と書いても、実際にDockerが持つ名前は `<プロジェクト名>_claude-state` になる。何をプロジェクト名と見なすかには優先順位がある。
- **devcontainer**は、その「プロジェクト名」を自分で計算して `docker compose --project-name ...` に渡してくる。だからVS Codeから開いたときと、自分で `docker compose up` したときとで、**別の名前のボリュームができる**。
- このプロジェクトでは、**現状維持（何も書かない）か、`name:` を明示して両者を揃えるか**の2択。判断材料は後述。

---

## 1. Docker単体の場合

Docker Engine（実際にボリュームを作る本体）には、**「プロジェクト」も「接頭辞」も存在しない。**渡された文字列がそのまま名前になる。

| コマンド | できるボリューム名 |
|---|---|
| `docker volume create claude-state` | `claude-state` |
| `docker volume create` （引数なし） | ランダムな名前 |
| `docker run -v claude-state:/data ...` | `claude-state`（無ければその場で作られる） |
| `docker run -v /data ...` （コロンの左側なし） | ランダムな名前（匿名ボリューム） |

名前の渡し方は**フラグではない**点に注意。`docker volume create` では位置引数（フラグ名を付けずに直接書く引数）、`docker run` では `-v` の値のコロンより左側がボリューム名になる。

### 匿名ボリュームがなぜ困るか

名前を省略すると使い捨てのボリュームができる。コンテナを作り直すと、**前のボリュームの名前が分からないので二度と掴めない**。永続化したいデータには必ず名前を付ける。

## 2. Docker Compose経由の場合

ここで初めて「接頭辞」が登場する。**Composeが、`docker-compose.yml` の中に書かれている `volumes:` に書いた名前（`claude-state` など）の頭に `<プロジェクト名>_` を付けてDockerに渡す**ため。

```
docker-compose.yml
volumes:
  claude-state:          ← compose ファイルの中だけで通じる「呼び名」
        │
        │  Compose が <プロジェクト名>_ を頭に足す
        ▼
  cc-dev-container_devcontainer_claude-state    ← Docker Engine が実際に持つ名前
```

### なぜ接頭辞を付けるのか

名前空間を分けるため。接頭辞が無いと、世の中の全ての `docker-compose.yml` が書きがちな `db-data` や `postgres-data` が、1台のマシン上で同じ1つのボリュームを取り合ってしまう。

### プロジェクト名（＝接頭辞）の決まり方

プロジェクト名は以下のような優先順位で決まる:

```
① -p / --project-name フラグ (`docker compose -p my-project up` のようにコマンドを打つ)
② COMPOSE_PROJECT_NAME 環境変数
③ docker-compose.yml ファイルのトップレベルに書く name: の値
④ compose ファイルがあるディレクトリ名
⑤ カレントディレクトリ名（compose ファイル未指定のとき）
```

このリポジトリで `cd .devcontainer && docker compose up` すると、④により**ディレクトリ名 `.devcontainer` から、プロジェクト名は `devcontainer`** となり、ボリュームは `devcontainer_claude-state` になる。

### 接頭辞を付けたくないとき

| 書き方 | 実際にできる名前 | 誰が作るか |
|---|---|---|
| `claude-state:` | `<プロジェクト名>_claude-state`（接頭辞が付いてしまう） | Compose |
| `claude-state:`<br>&nbsp;&nbsp;`name: my-vol` | `my-vol`（接頭辞なし） | Compose |
| `claude-state:`<br>&nbsp;&nbsp;`external: true` | `claude-state`（接頭辞なし） | **事前に自分で作っておく** |

## 3. devcontainerの場合

VS Code の Dev Containers 拡張が、**裏で `docker compose -p <計算した名前> up` を代わりに実行している**ため、その結果としてボリューム名に接頭辞が付く。

```
VS Code の Dev Containers 拡張（Mac側で動く）
   │
   │  こういうコマンドを組み立てて実行する ↓
   ▼
docker compose -p cc-dev-container_devcontainer \
               -f .devcontainer/docker-compose.yml up
   │
   ▼
Docker Compose  … -p で渡された名前を接頭辞にする
   │
   ▼
Docker Engine   … cc-dev-container_devcontainer_claude-state を作る
```

`-p` はCompose本来の優先順位で最上位なので、**devcontainerが計算した名前が必ず勝つ。**

### では、devcontainerが接頭辞をどう計算するか

devcontainers/cli の `src/spec-node/dockerCompose.ts` の `getProjectName()` より:

```
① COMPOSE_PROJECT_NAME 環境変数
② カレントディレクトリの .env 内の COMPOSE_PROJECT_NAME
③ docker-compose.yml のトップレベルに書く name: の値
④ compose ファイルが <ワークスペース>/.devcontainer/ にある場合
     → `<ワークスペースのフォルダ名>_devcontainer`
     * ここで、ワークスペースというのは、VS Codeで「開いた」Mac側のフォルダ名のこと
⑤ それ以外 → compose ファイルがあるフォルダ名
```

このリポジトリは④に当たるので、`cc-dev-container` + `_devcontainer` = **`cc-dev-container_devcontainer`**。

### 結果：起動ルートによって別のボリュームになる

| 起動方法 | プロジェクト名 | ボリューム名 |
|---|---|---|
| VS Codeの Dev Containers で開く | `cc-dev-container_devcontainer` | `cc-dev-container_devcontainer_claude-state` |
| `cd .devcontainer && docker compose up` | `devcontainer` | `devcontainer_claude-state` |

`devcontainer.json` には「素の `docker compose up` でも同じ環境になるよう」と書いてあるが、**ボリュームに関してはこの2つはずれている**（手動起動すると空のボリュームができ、Claude Codeの再ログインが必要になる）。

### 注意：別の場所に同じ名前のワークスペースを作ると、同じボリュームを使ってしまう

上の④の場合、プロジェクト名に使われるのは、**ワークスペース（VS Codeで開いたフォルダ）の名前だけ**。

そのため、別の場所に同じ名前のワークスペースを作ると、`claude-state` などのボリューム名が完全に一致し、別プロジェクトのつもりでも同じボリュームを共有してしまう。

```
~/work/cc-dev-container/  ┐
                          ├─ ワークスペース名はどちらも cc-dev-container
~/tmp/cc-dev-container/   ┘
        │
        ▼  ④ のルールでプロジェクト名を計算
cc-dev-container_devcontainer（どちらも同じになる）
        │
        ▼  docker-compose.yml のボリューム名（例：claude-state）を後ろに付ける
cc-dev-container_devcontainer_claude-state（ボリューム名が完全に一致）
        │
        ▼
別プロジェクトのつもりが、同じボリューム（claude-state / claude-bashhistory / postgres-data）を共有してしまう
```

`docker-compose.yml` のコメントにある「別の場所で同じフォルダ名のプロジェクトを作ると競合する」という注意書きは、この挙動を指している。


## まとめ

- ボリューム名は専用フラグではなく、使う手段ごとに以下のように指定する（名前を省略するとランダム名になる）。
  - Docker単体でボリュームを作るとき：`docker volume create <名前>`（位置引数）
  - Docker単体でコンテナを起動するとき：`docker run -v <名前>:/data ...`（`-v` のコロンの左側）
  - Docker Compose を使うとき：`docker-compose.yml` の `volumes:` に書く名前（例：`claude-state:`）
- **頭に `<プロジェクト名>_` を付けるのは Docker Compose の仕組み**。Docker 本体には接頭辞という概念はなく、Compose から渡された文字列をそのまま1つのボリューム名として扱うだけ。
- **接頭辞になるプロジェクト名は、`-p` フラグ > `COMPOSE_PROJECT_NAME` 環境変数 > `docker-compose.yml` の `name:` > ディレクトリ名 の優先順位で決まる**（どれも指定しなければディレクトリ名が使われる）。
- **VS Code の Dev Containers 拡張は、裏で `docker compose -p <ワークスペース名>_devcontainer ...` を実行する**。そのため、自分で `docker compose up` したとき（ディレクトリ名が接頭辞になる）とは別のボリュームができる。

## 参照

- [docker volume create](https://docs.docker.com/reference/cli/docker/volume/create/)
- [Compose file reference — volumes](https://docs.docker.com/reference/compose-file/volumes/)
- [Specify a project name](https://docs.docker.com/compose/how-tos/project-name/)
- [devcontainers/cli — dockerCompose.ts](https://github.com/devcontainers/cli/blob/main/src/spec-node/dockerCompose.ts)
