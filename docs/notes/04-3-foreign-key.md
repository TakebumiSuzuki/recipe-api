# Step 4-3. 外部キー（ForeignKey）とリレーション（relationship）完全ガイド - 学習ノート

対応: `challenge-spec.md` 第2段階 / Step 4「users と recipes を書く（1対多）」のうち、
`recipes.user_id` の外部キー設定、リレーション定義、および親を削除したときの連動動作をまとめたノート。

---

## 前提：外部キーの設定は「2つの層」に分かれている

ここが最初の関門。同じ「親を消したら子をどうするか」という話が、**別々の場所に2回**出てくる。

```
┌─ DB層（PostgreSQL が動かす） ───────────────────────┐
│   ForeignKey(..., ondelete=...)                     │
│   → DELETE 文が届いたとき DB が何をするか            │
└─────────────────────────────────────────────────────┘
┌─ ORM層（Python / SQLAlchemy が動かす） ─────────────┐
│   relationship(cascade=..., passive_deletes=...)    │
│   → session.delete() したとき Python が何をするか    │
└─────────────────────────────────────────────────────┘
```

**`ondelete` の値を決めたら、それに合わせて ORM 側もセットで決める**必要がある。
後半の「場合分け」がこのノートの本題。

---

## 1. カラムの書き方（ForeignKey / DB層）

```python
user_id: Mapped[int] = mapped_column(ForeignKey("users.id"))
```

### `ForeignKey` に書くのは「テーブル名.カラム名」

**クラス名ではない。** `__tablename__` に書いた名前のほう。

```python
ForeignKey("users.id")   # ○ __tablename__ = "users"
ForeignKey("User.id")    # ✗ クラス名。上と同じ CompileError になる
```

---

## 2. `relationship()` の書き方（ORM層）

```python
# recipe.py（「多」側）
user: Mapped["User"] = relationship(back_populates="recipes")

# user.py（「1」側）
recipes: Mapped[list["Recipe"]] = relationship(back_populates="user")
```

### 第一引数は要らない

SQLAlchemy 2.0 では `Mapped["User"]` という注釈から相手クラスを推論する。
`relationship("User", ...)`の様に書いても動くが冗長。

### `back_populates` の存在意義（なぜ双方向で書くのか？）

> **DB（SQL）を介さず、Python のメモリ上（セッション内）で片方のリレーション属性を変更した際に、もう片方にも即座に自動反映させて整合性を保つための仕組み。**

* **これがないとどうなるか？**
  `recipe.user = user` と代入しても、DB にコミットするまでは `user.recipes` のリストは空（`[]`）のままになり、メモリ上でオブジェクト同士の不整合が起きます。
* **なぜ双方に書くのか？**
  片方が変更されたとき、相手側クラスの「どのプロパティ名（`user` なのか `recipes` なのか）」を連動して更新すればよいかを互いに教え合う必要があるためです。

---

## 3. `ondelete` に書ける値（DB側の設定）

`ondelete` に渡せる文字列は、次のいずれかでなければならない。

```
RESTRICT | CASCADE | SET NULL | SET DEFAULT | NO ACTION
```

この5つの選択肢は、**SQL標準規格（ANSI SQL）の外部キー定義（`ON DELETE ...`）と1対1で対応**しています（SQLAlchemy独自のものではなく、DB自体の機能）。

### 重要な前提：外部キーは「一方向」かつ「必ず親子」になる

* **連動動作は「親 → 子」の一方向のみ**
  * 外部キーは子側の列に貼るため、親が消えたときの連動（`CASCADE` 等）は機能しますが、**子を消しても親には何の影響もありません**。
* **1対1 関係であっても完全に対等な関係は存在しない**
  * RDBの構造上、1対1 も「子テーブルの外部キーに `UNIQUE` 制約をつけたもの」に過ぎず、必ずどちらかが親（参照される側）、どちらかが子（外部キーを持つ側）という主従関係になります。
  * そのため、例えば `Profile` に `User` の外部キーを貼った場合、`Profile` を削除しても `User` が連動して消えるようなDB制約は作れません。

---

## 4. 削除連動の大原則：DBファースト ＆ `passive_deletes=True` の徹底

ここからが本題。親を削除したときの連動動作を設計する際は、以下の2大原則を徹底する。

1. **DB（PostgreSQL）側が「主」、ORM（SQLAlchemy）側は「従」**
   データの整合性を保証する最後の砦は DB エンジン。まず要件に合わせて DB 側の `ondelete` を決め、ORM 側はその決定に機械的に合わせるだけにする。
2. **`passive_deletes=True` を事実上のデフォルトにする**
   SQLAlchemy の既定値（`passive_deletes=False`）は、親の削除時に**未ロードの子を SELECT で全件取得**してから処理する。`passive_deletes=True` にすると、この事前 SELECT が省略され、**未ロード分の後始末は DB エンジンに任せる**ことができる。
   ただし、**ロード済みの子に対しては `passive_deletes=True` でも通常通り cascade 処理が走る**（DELETE や UPDATE SET NULL などが発行される）。

---

## 5. 実務で使う「4パターンのあんちょこ」

要件に応じて ForeignKey のカラムに `ondelete=` を設定し、対応するテンプレートを機械的に適用する。

### パターン1："CASCADE"（親と一緒に子も消す、道連れ）
* **ビジネス要件**: ユーザー退会時、下書きや通知などの不要データも一括削除する。
  ```python
  # recipe.py
  user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
  ```
  ```python
  # user.py
  recipes: Mapped[list["Recipe"]] = relationship(
      back_populates="user",
      cascade="all, delete-orphan",
      passive_deletes=True,
  )
  ```

* **実行時の動作（時系列）**
  ```text
  session.delete(user)   ──①【メモリ】親に「削除予定」フラグ。ロード済みの子にも削除フラグ（SQLは出ない）
        │                     ※ 未ロードの子は SELECT せず放置
  session.flush()        ──②【SQL発行】ロード済みの子に DELETE → 親に DELETE を送信
        │                     └─ DELETE FROM recipes WHERE recipes.id IN (...); -> 1回のSQLで一括処理
        │                     └─ DELETE FROM users WHERE users.id = 1;
    [PostgreSQL]         ──③【DB内部】ON DELETE CASCADE が発動し、未ロードだった子を削除
        │
  session.commit()       ──④【確定・解放】DBコミット完了 ＆ メモリから安全に破棄
  ```

---

### パターン2："RESTRICT"（子が1件でも残っていれば親を消させない、防衛）
* **ビジネス要件**: 注文履歴や請求書、公開済みコンテンツがあるユーザーは削除させない。
  ```python
  # recipe.py
  user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="RESTRICT"))
  ```
  ```python
  # user.py
  recipes: Mapped[list["Recipe"]] = relationship(
      back_populates="user",
      passive_deletes=True,  # cascade は書かない
  )
  ```
  * PostgreSQL では `NO ACTION` もほぼ同じと考えて良い。（子が残っていれば削除を拒絶）。
  * SQLAlchemy側では、cascade を指定しない場合、「親が消えるなら、子の外部キーを NULL にして切り離そう」と動作する（de-association）。

* **実行時の動作（時系列）**
  子レコードが「未ロードか」「ロード済みか」によってエラーになる経路が異なります（どちらの場合でも親の削除は阻止されます）。

  **【ケースA：子がすべて未ロードの場合（一般的なケース）】**
  ```text
  session.delete(user)   ──①【メモリ】親に「削除予定」フラグ（未ロードの子は SELECT せず放置）
        │
  session.flush()        ──②【SQL発行】親の DELETE だけを送信
        │                     └─ DELETE FROM users WHERE users.id = 1;
    [PostgreSQL]         ──③【DB内部】未ロードの子が残っているため、外部キー制約 (RESTRICT) で拒絶！
        │
      [Error]           ──④【安全停止】IntegrityError (FOREIGN KEY constraint failed) でロールバック
  ```

  **【ケースB：ロード済みの子がいる場合】**
  ```text
  session.delete(user)   ──①【メモリ】親に「削除予定」フラグ。ロード済みの子の FK を None にする変更フラグ
        │
  session.flush()        ──②【SQL発行】ロード済みの子を NULL にしようと UPDATE を送信
        │                     └─ UPDATE recipes SET user_id = NULL WHERE ...;
    [PostgreSQL]         ──③【DB内部】user_id は NOT NULL のため、NOT NULL 制約違反で拒絶！
        │                     ※ 親の DELETE FROM users は送信すらされない
      [Error]           ──④【安全停止】IntegrityError (NOT NULL constraint failed) でロールバック
  ```

---

### パターン3："SET NULL"（親は消すが子は残す、投稿者未設定化）
* **ビジネス要件**: ユーザー退会時、投稿されたレシピやレビュー自体はサイト上に残す。
  ```python
  # recipe.py
  user_id: Mapped[int | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))
  ```
  ```python
  # user.py
  recipes: Mapped[list["Recipe"]] = relationship(
      back_populates="user",
      passive_deletes=True,  # cascade は書かない
  )
  ```
  * **`Mapped[int | None]`（NULL許容）が必須**。NOT NULL だと DB 側で NULL 更新できず制約違反エラーになる。

* **実行時の動作（時系列）**
  ```text
  session.delete(user)   ──①【メモリ】親に「削除予定」フラグ。ロード済みの子の user_id を None にする変更フラグ
        │                     ※ 未ロードの子は SELECT せず放置
  session.flush()        ──②【SQL発行】ロード済みの子に UPDATE SET NULL → 親に DELETE を送信
        │                     └─ UPDATE recipes SET user_id = NULL WHERE ...;
        │                     └─ DELETE FROM users WHERE users.id = 1;
    [PostgreSQL]         ──③【DB内部】ON DELETE SET NULL が発動し、未ロードだった子の user_id を NULL 更新
        │
  session.commit()       ──④【確定・解放】DBコミット完了 ＆ 親をメモリから安全に破棄（子は残る）
  ```

---

### パターン4："SET DEFAULT"（親が消えたらデフォルト値に戻す）
* **ビジネス要件**: 担当者が退会した場合、タスクの担当者を「未割り当て（ID: 0 や システム管理ユーザー）」に変更する。
  ```python
  # recipe.py
  user_id: Mapped[int] = mapped_column(
    ForeignKey("users.id", ondelete="SET DEFAULT"),
    server_default="..."
  )
  ```
  ```python
  # user.py
  recipes: Mapped[list["Recipe"]] = relationship(
      back_populates="user",
      passive_deletes=True,  # cascade は書かない
  )
  ```
  * **`server_default="..."` の指定が必須**。DB カラムにデフォルト値が設定されていないと更新時にエラーになる。
  * カラム型は `Mapped[int]`（NOT NULL）。デフォルト値（例: 0）が常に入るため、NULL は不要。

* **実行時の動作（時系列）**
  子レコードが「未ロードか」「ロード済みか」によって動作が異なります。

  **【ケースA：子がすべて未ロードの場合（正常系）】**
  ```text
  session.delete(user)   ──①【メモリ】親に「削除予定」フラグ（未ロードの子は SELECT せず放置）
        │
  session.flush()        ──②【SQL発行】親の DELETE だけを送信
        │                     └─ DELETE FROM users WHERE users.id = 1;
    [PostgreSQL]         ──③【DB内部】ON DELETE SET DEFAULT が発動し、子の user_id をデフォルト値に更新
        │
  session.commit()       ──④【確定・解放】DBコミット完了 ＆ 親をメモリから安全に破棄（子は残る）
  ```

  **【ケースB：ロード済みの子がいる場合（エラー）】**
  ```text
  session.delete(user)   ──①【メモリ】親に「削除予定」フラグ。ロード済みの子の user_id を None に設定（切り離し）
        │
  session.flush()        ──②【SQL発行】ロード済みの子を NULL にしようと UPDATE を送信
        │                     └─ UPDATE recipes SET user_id = NULL WHERE ...;
    [PostgreSQL]         ──③【DB内部】user_id は NOT NULL のため、NOT NULL 制約違反で拒絶！
        │                     ※ 親の DELETE FROM users は送信すらされない
      [Error]           ──④【安全停止】IntegrityError (NOT NULL constraint failed) でロールバック
  ```
  > **⚠ 注意：SET DEFAULT を安全に使うには、子を事前にロードしないこと**
  > `passive_deletes=True` を設定しているので、意図的に `user.recipes` にアクセスしない限り子はロードされず、ケースA（正常系）が走る。ただし、うっかりロード済みの子がいるとケースB（NOT NULL 制約違反）で失敗するため注意が必要。または、`passive_deletes="all"`　を設定するという回避策もある。これだと子を無視するのでDB側は問題なく親の削除、子の Default 値への変更が問題なく通る。ただ、SQLAlchemy側のデーターもそれに合わせて手動でアップデートする必要がある。

---

### コラム：コミット時、裏側で何が起きているのか？（expired と lazy refresh）

`session.commit()`では、メモリ側で以下の重要な処理が自動的に行われています。

1. **コミットした瞬間：Session 内の全キャッシュが「有効期限切れ（expired）」になる**
   * コミットが成功すると、DB の 1 行に対応する各オブジェクト（例：`user`）の属性辞書（`__dict__`）から、`id` を含めた DB カラムの属性（`id`, `name`, `age` 等）がすべて消去され、期限切れ（expired）フラグが立ちます（既定の `expire_on_commit=True` の場合）。
   * ただしオブジェクト自体は Session から切り離されず、次の 2 つの管理情報だけは残ります。
     * **オブジェクト側（`_sa_instance_state`）**：そのオブジェクトの主キー（ID）と期限切れフラグ → 後で属性に触れたとき、この ID で自動 `SELECT` できる。
     * **Session 側（Identity Map）**：「主キー → そのオブジェクト」の対応表 → 後で同じ ID を再取得しても、別インスタンスを作らず同じオブジェクトとして扱える。
   * 自身のコミットに伴う DB
  側の変更（制約・トリガー）に加え、次期トランザクションで他者による更新も正しく読み込むため、メモリ上の属性値を一旦消去する安全設計です。

2. **再ダウンロードは「完全に lazy（遅延ロード）」で行われる**
   * コミットした瞬間に全データを一斉に DB から再取得（SELECT）するわけではありません。
   * コミット後、Python コードでそのオブジェクトの属性（例: `recipe.user_id`）に**次にアクセスした瞬間に初めて、裏で自動的に `SELECT` が走り、DB の最新値を取り直します（lazy な暗黙の refresh）**。
   * この仕組みのおかげで、DB 側で `NULL` や初期値に書き換わった最新値が、Python 側のメモリへ自動的かつ安全に同期されます。

---

## 6. チートシート早見表

| パターン | DB (`ondelete`) | カラム型 | `relationship()` 側の記述 | 発行されるSQL | DB側の連動処理 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **1. CASCADE** | `CASCADE` | `Mapped[int]` | `cascade="all, delete-orphan", passive_deletes=True` | ロード済み子の DELETE + 親の DELETE | 未ロード子を道連れ DELETE |
| **2. RESTRICT** | `RESTRICT` | `Mapped[int]` | `passive_deletes=True` | 未ロード時: 親の DELETE<br>ロード済時: 子の UPDATE SET NULL | 未ロード時: 外部キー制約で拒絶<br>ロード済時: NOT NULL 制約違反で拒絶 |
| **3. SET NULL** | `SET NULL` | `Mapped[int \| None]` | `passive_deletes=True` | ロード済み子の UPDATE SET NULL + 親の DELETE | 未ロード子の FK を NULL 更新 |
| **4. SET DEFAULT**| `SET DEFAULT` | `Mapped[int]` | `passive_deletes=True` | 未ロード時: 親の DELETE<br>ロード済時: 子の UPDATE SET NULL | 未ロード時: SET DEFAULT で初期値に更新<br>ロード済時: NOT NULL 制約違反で拒絶 |

> **補足：`passive_deletes="all"` について**
> `passive_deletes="all"` にすると、ロード済みの子に対しても一切の cascade 処理をスキップし、親の DELETE 1本だけを発行する。しかし、Session 内のロード済み子オブジェクトに一切、削除/更新フラグが立たないため、commit 後にそれらにアクセスすると `ObjectDeletedError` などの不整合が起きうる（Cascadeで子をdeleteする場合）。Session の整合性を自動で保てる `passive_deletes=True` が推奨。

---

### Cascade 項目別の挙動一覧表

`relationship(cascade=...)` の各設定値と、何も書かなかった場合（デフォルト）の動作対応表です。

| 項目名 | `cascade` に書いた時の動き | 何も書かないとき（デフォルトの動き） |
| :--- | :--- | :--- |
| **`save-update`** | **親の `add` 時に子にも保存予定フラグをつける**<br>👉 結果的に flush / commit 時に親子両方に INSERT / UPDATE の SQL が発行される | **デフォルトで有効（左と同じ）**<br>👉 書かなくても自動で子にも保存予定フラグがつき、SQL が発行される |
| **`merge`** | 親を `merge` したら子も自動更新 | **自動で動く**（左と同じ） |
| **`delete`** | **親の `delete` 時に子にも削除フラグをつける**<br>👉 結果的に flush / commit 時に親子両方に DELETE の SQL が発行される | **親に削除フラグ、子に親IDの NULL 更新フラグ（変更フラグ）がつく**<br>👉 結果的に flush / commit 時に整合性を保つため子の親IDを NULL 更新する UPDATE SQL が発行される |
| **`expunge`** | 親をセッションから外したら子も外す | **動かない**<br>👉 親だけ外れ、子は残る |
| **`refresh-expire`** | **右の動きに加えて、子オブジェクト本体たちも expire された状態になる** | • 親の `expire()` ➔ 親の全属性（カラム＋リレーション枠）が expire される<br>• 親の `refresh()` ➔ 上記の `expire()` を実行した後、カラムのみ SELECT で再取得（※リレーション枠の方は、再取得されず、expire されたままになる点に注意！） |
| **`delete-orphan`** | **親のリストから外された子に削除フラグをつける**<br>👉 結果的に flush / commit 時にその子の DELETE の SQL が発行される | **削除フラグではなく親IDの NULL 更新フラグがつく**<br>👉 子は消さず、親IDを NULL 更新する UPDATE SQL が発行される |

* 上から 5 つ（`save-update` 〜 `refresh-expire`）を一括有効化する指定が **`cascade="all"`**。
* 一番下の **`delete-orphan`** は `all` に含まれないため、完全な従属関係（親子一蓮托生）にする場合は **`cascade="all, delete-orphan"`** と個別指定が必要。
* 何も書かない場合（デフォルト）は **`save-update, merge`** のみ有効。`delete` が動かないため、親削除時に子には削除フラグではなく**親IDを NULL にする変更フラグ（UPDATE 待ち）が付き**、flush 時に子の外部キーを `NULL` にしようとする（これが NOT NULL 制約違反を引き起こす原因）。

> **💡 `session.delete()` と `cascade="delete"` の仕組み（メモリ操作とSQL発行の2段階）**
> * **① `session.delete(親)` 実行時（メモリ上の操作・SQLは飛ばない）**:
>   * `cascade="delete"` が**ある**場合：親に「削除予定（deleted）」フラグが付くと連動して、**メモリ上の子オブジェクトにも「削除予定」フラグが付く**。
>   * `cascade="delete"` が**ない**場合（デフォルト）：親に削除フラグが付き、子には削除フラグではなく**親IDを NULL にする変更フラグ（UPDATE 待ち）が付く**。
> * **② その後の `session.flush()` / `commit()` 実行時（SQL発行）**:
>   * `cascade="delete"` あり：子にも削除フラグがあるため、**親も子も `DELETE` クエリが送信される**。
>   * `cascade="delete"` なし：子は消さずに親との関係だけ解除しようとして、**子の外部キーを `NULL` にする `UPDATE` クエリが送信される**（外部キーが NOT NULL の場合はここで拒絶されエラー）。

---

### `refresh-expire` の詳細まとめ

#### 1. 仕組みとオン／オフの違い
**「親に対して `session.refresh()` または `session.expire()` を呼んだとき、親の全属性（カラム＋リレーション枠）だけでなく、リレーション先の子オブジェクト本体のキャッシュも一緒に破棄（expire）する」** 設定です。

* **前提となる大原則（Identity Map の仕様）**:
  * SQLAlchemy のセッションには、**「すでにメモリ上にある未 expire のオブジェクトに対しては、後から `SELECT` で行を取り直しても中身（カラム値）を上書きせず、新しく取得した情報を捨てる」** という原則がある（`populate_existing=True` を使わない限り）。
  * そのため、既存オブジェクトの中身をDBの最新値で更新するには、**再取得の前にキャッシュを破棄（expire）しておくこと**が前提になる。
* **`expire()` / `refresh()` の内部動作（2ステップ）**:
  1. **キャッシュの破棄（expire）**: まず親の全属性（カラム＋リレーション枠）を強制破棄する（`refresh-expire` がオンなら、ここで**ついでに子オブジェクト本体も expire** する）。**`session.expire(親)` はここで終了**。
  2. **親の即時再取得（`refresh()` のみ）**: 直後に親のカラムだけ `SELECT` を飛ばして最新値を詰め直す（デフォルト設定では、子リスト `user.items` はこの場では取得されず、後で触れた瞬間に遅延ロードされる）。
  * ※ `refresh-expire` がオンでも、この時点で**子供の `SELECT`（再取得）クエリは走らない**。あくまでキャッシュを空（expire）にしておくだけ。
* **オン／オフの挙動の違い（同一トランザクション内）**:
  親（`User`）と読み込み済みの子（`Item`）がメモリ上にある状態で `session.refresh(user)` を呼んだ場合：
  * **オフ（デフォルト）**:
    * 親: カラムは最新化され、リレーション枠（`user.items`）は expire される。
    * 子本体: **何もしない（未 expire のまま古いキャッシュが残る）**。
    * 👉 後で `user.items` を参照すると子の `SELECT` が走り、DB上で新しく追加・削除された子の有無はリストに反映される。しかし上記の原則により、**すでに読み込み済みの子についてはDBから取得した値が捨てられて上書きされない**ため、DB側で書き換わっていても手元の `item.name` は古いままになる。
  * **オン（`refresh-expire`）**:
    * 親: カラムは最新化され、リレーション枠（`user.items`）は expire される。
    * 子本体: **親と一緒にキャッシュが破棄（expire）される**。
    * 👉 後で `user.items` を参照すると子の `SELECT` が走り、DB上で新しく追加・削除された子の有無がリストに反映されるだけでなく、**空（expire 済み）になった既存の子オブジェクトへもその場で最新データが詰め直される**（※`user.items` を通さず手元の `item.name` を直接参照した場合も、その瞬間に裏で `SELECT` が走って最新化される）。

#### 2. よくあるシチュエーションと疑問点
* **`commit()` の直後に `session.refresh(user)` を呼ぶ場合は？**
  * 👉 **オンでもオフでも挙動は全く同じ。**
  * `commit()` した瞬間にそもそも子供も含め全オブジェクトが expire されるため、オン・オフの差は出ない。
* **子供も「その場で即座に」最新化したい場合は？**
  * **`session.refresh(user)`（引数なし）**：不可。`refresh-expire` がオンでも、その場では `items` の SELECT は飛ばず、`user.items` のリストも子の中身もその場では更新されない（expire するだけ）。
  * **`session.refresh(user, attribute_names=["items"])`（引数あり）**：不可。その場で `items` の全カラムを `SELECT` するため、`user.items` の構成（追加・削除）や未ロードの子は最新値で読み込まれるが、引数指定時は `refresh-expire` がオンでも無視される（無効扱いされる）ため、**すでにメモリにロード済みの子オブジェクトの中身（`item.name` 等）は上書きされず古いまま**になる。
  * 👉 **解決策**：その場で子の中身まで確実に最新化したい場合は、**`select` ＋ `selectinload` ＋ `populate_existing=True`** で取り直す（次の「7. 方針」を参照）。

#### 3. 設定の重要度
* **結論：重要度は「極めて低い」。基本はデフォルト（オフ）のままでOK。**
  1. そもそも手動で `expire()` を呼ぶ機会がほとんどない。
  2. `refresh()` を呼ぶ場面の多くは「新規作成時や `commit()` の直後」だが、その状況ではオン・オフの差が出ない。
  3. 「同一トランザクション内で親を refresh した際、メモリ上にある子のキャッシュも連鎖して破棄させたい」という極めて限定的なケース以外で影響しないため。

---

## 7. 方針：expire / refresh の連動は「populate_existing で取り直す」

`refresh()` と `refresh-expire` の組み合わせは挙動が分かりにくいため（下表）、**リレーションがある場合は cascade に頼らず、クエリで明示的に取り直す**。

### `session.refresh(user)` の挙動まとめ（実機確認：SQLAlchemy 2.1.3）

| | 親のカラム | 親のリレーション属性 | 子オブジェクト自身 | 後で `user.items` を参照したとき |
| :--- | :--- | :--- | :--- | :--- |
| `attribute_names` なし × オフ（既定） | 全て最新化 | expire される | 何もしない | SQL は飛ぶが **子の値は古いまま** |
| `attribute_names` なし × オン | 全て最新化 | expire される | **expire される** | SQL が飛び **最新値になる** |
| `attribute_names=["name"]` × オン/オフ | 指定列のみ最新化 | 何もしない | 何もしない | SQL は飛ばず、メモリの値のまま |
| `attribute_names=["items"]` × オン/オフ | 何もしない | 即座に再取得 | 何もしない | リストの構成（追加・削除）と未ロードの子は最新、**既存の子の値は古いまま** |

* `attribute_names` を渡すと、**`refresh-expire` の設定は無視される**（内部で cascade 処理を通らないため）。
* 「SQL が飛んだのに古いまま」になるのは、DB から全カラムが返ってきても、**expire されていない既存オブジェクトは上書きせず DB の値を捨てる**という Identity Map の仕様のため（メモリにまだない未ロード／新規追加の子はそのまま新しく作られる）。

### 推奨：`select` ＋ `selectinload` ＋ `populate_existing=True`

```python
stmt = (
    select(User)
    .where(User.id == user_id)
    .options(selectinload(User.items))
    .execution_options(populate_existing=True)  # メモリ上の値を DB の値で上書き
)
user = session.scalars(stmt).one()
# session.get(User, user_id, populate_existing=True) でも可（リレーションは含まない）
```

* 親も、`selectinload` で取った子も、まとめて DB の値で上書きされる（cascade 設定は不要）。
* **注意1：結果を読み出さないと上書きされない。** `session.execute(stmt)` だけでは古いまま。`.scalar_one()` / `.all()` / `for` などで行を読み出した時点で上書きされる。
* **注意2：未 flush のローカル変更は残る。** `refresh()` はローカル変更を捨てて DB の値に戻すが、`populate_existing` は変更済みの属性を上書きしない。
* **そもそも必要な場面は少ない。** `commit()` 後は全オブジェクトが expire されるので、普通に再取得すれば最新値になる。`populate_existing` が必要なのは「同じトランザクション内で、DB 側が別経路（生 SQL、トリガー、他接続など）で変わった」場合。

### `refresh()` を使ってよい場面

* ローカルの変更を捨てて DB の値に戻したいとき
* 1つのオブジェクトの **自分のカラムだけ** を取り直したいとき（例：flush/commit 後に DB 側で生成された `server_default` の値を読む）

---

## 8. 非同期（AsyncSession）で commit 後にモデルを返すときの注意

### 何が起きるか

既定の `expire_on_commit=True` では、`commit()` で全属性が expire される。
非同期では、**expire された属性に同期コード（FastAPI / Pydantic の JSON 構築など）からアクセスすると、裏で遅延ロードの SELECT を走らせようとして失敗する**。

```python
async def create_user(session: AsyncSession, data) -> User:
    user = User(**data)
    session.add(user)
    await session.commit()
    return user   # ← この user は expire 済み

# その後、レスポンス構築で user.name にアクセス
# → セッションがまだ開いている：MissingGreenlet（StatementError に包まれて出る）
# → セッションが閉じた後　　　：DetachedInstanceError
```

`commit()` の直後に `user.id` を読むだけでも同じエラーになる（`id` も expire されているため）。

### 基本対策：`expire_on_commit=False` にする（公式推奨）

非同期（`AsyncSession`）では、セッション生成時に **`expire_on_commit=False`** を指定するのが基本です（公式ドキュメントでも推奨）。

```python
async_session = async_sessionmaker(engine, expire_on_commit=False)
```

これにより、`await session.commit()` してもメモリ上の属性が expire されなくなるため、**ロード済みのカラム（`user.id`, `user.name` 等）はそのまま同期コード（FastAPI / Pydantic）から読める**ようになります。

ただし、`expire_on_commit=False` で全問題が解決するわけではありません。この設定を前提に、次の 3 つの落とし穴だけ押さえておく必要があります。

---

### `expire_on_commit=False` 前提での注意点と対処法

#### 1. 未ロードのリレーションに触れると `MissingGreenlet` になる
`expire_on_commit=False` が守るのは **「すでにメモリ上にある値」だけ** です。
まだロードしていないリレーション（例：`user.posts`）に同期コードからアクセスすると、遅延ロード（Lazy Load）が走ろうとして `MissingGreenlet`（セッション終了後なら `DetachedInstanceError`）で失敗します。

* **対処法（推奨）**：`select()` の時点で `selectinload` を付けて事前にロードしておく。
  ```python
  stmt = select(User).where(User.id == user_id).options(selectinload(User.posts))
  user = (await session.scalars(stmt)).one()
  ```
* すでに `user` を持っていて、未ロードの `posts` だけ後から読み込みたい場合は `await session.refresh(user, attribute_names=["posts"])` でも可（親のカラムは expire されないため消えない）。
  * ※ **新規作成時の罠**：`user = User(name="Alice")` で作って `commit()` した直後でも、`posts` を渡していなければ「空リスト `[]`」ではなく「未ロード扱い」のまま。そのままレスポンスで `user.posts` に触れると裏で `SELECT` が走ろうとして `MissingGreenlet` で落ちる（`User(name="Alice", posts=[])` と空リストを明示しておけば回避できる）。

#### 2. DB 側で自動生成・更新された値は自動で反映されない
`commit()` で再読み込みが走らないため、DB 側のトリガー、`onupdate`、`server_default`（特に `UPDATE` 時の `updated_at` など）はメモリ上に自動反映されません。

* **カラムだけ最新化したい場合**：`await session.refresh(user)` を呼ぶ。
* **リレーションも返す場合の注意**：引数なしの `await session.refresh(user)` は親の属性を全部リセットするため、事前にロードしていた `user.posts` も未ロード（expire）に戻ってしまう（`cascade` 設定に関係なく）。その場合の対処は次の 2 通り：
  1. **`select` ＋ `selectinload` ＋ `populate_existing=True` で取り直す（推奨）**：親も子の中身もまとめて DB の最新値で確実に上書きできるため最も安全。
  2. **`refresh()` を続けて 2 回呼ぶ（簡易策・注意点あり）**：
     * 1回目 `await session.refresh(user)` で親のカラムを最新化し、2回目 `await session.refresh(user, attribute_names=["posts"])` で未ロードに戻った `user.posts` を読み込み直す。
     * **注意点**：逆順だと後の `refresh(user)` が `posts` を再び未ロードに戻してしまうため不可。また、すでにメモリにある子の中身（`post.title` 等）まで最新化するには、1回目の時点で子も一緒に expire される状態（`refresh-expire` オン）が必要になり設定依存になる。

#### 3. 同一セッション内で「同じ行を 2 回読む」と古いキャッシュが返る
`commit()` してもキャッシュが消えないため、同じ `AsyncSession` 内で次のような操作をすると Identity Map の古い値が優先されます。

* `commit()` を挟んで同じ行を再 `select()` する場合（1 回挟んだだけでも起きる）
* `Depends`（例：`get_current_user`）で先に読んだモデルを、エンドポイント内で `with_for_update()` して最新値で取り直したい場合

このケースでは **`execution_options(populate_existing=True)`** を付けて取り直します（セクション 7 を参照）。
※ 通常の FastAPI（1 リクエスト＝1 セッション、最後に 1 回だけ `commit()` して終了するフロー）であれば、このケースはめったに起きません。

---

### まとめ（`expire_on_commit=False` 前提）

| 状況（`commit()` 後に何を読みたいか） | やること | ポイント |
| :--- | :--- | :--- |
| **`user` のカラムだけ読む**（`posts` は読まない） | `await session.commit()` のあとそのまま読む | `updated_at` 等 DB 自動更新値も読むなら `await session.refresh(user)` |
| **新規作成後に `user.posts` も読む**（0件） | `User(name="Alice", posts=[])` で作成する | `posts=[]` を省略すると未ロード扱いで `MissingGreenlet` になる |
| **取得・更新後に `user.posts` も読む** | 最初の `select` に `options(selectinload(User.posts))` を付ける | `commit()` 後もメモリに残る（DB 側の自動変更は反映されない） |
| **取得済みの `user` に未ロードの `posts` だけ後から足す** | `await session.refresh(user, attribute_names=["posts"])` | 初回ロード専用（すでにメモリにある子の値までは上書きしない） |
| **DB 側の自動変更も含め親子まとめて最新化する** | `commit()` 後に `select` ＋ `selectinload` ＋ `populate_existing=True` | メモリ上の既存オブジェクトを DB の最新値で強制上書きする |
