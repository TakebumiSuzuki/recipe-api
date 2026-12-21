# Step 4-5. 日時・タイムゾーン・デフォルト値の罠（メンタルモデル構築ガイド）

対応: `challenge-spec.md` 第2段階 / Step 4 の派生

---

## 目的

`Recipe` モデルの `created_at` や `published_on` / `published_at` を設計・実装する際、次のような疑問や落とし穴に直面します。

- 「DB 側でサーバー時刻を自動入力したい時、アプリ側からはどう値を送ればいいのか？」
- 「`created_at=None` を送ると `server_default` が発動して時間が入るのか？」
- 「Python の `datetime` や `time` には、最初からタイムゾーン情報が含まれているのか？」
- 「`DateTime(timezone=True)` と書けば、アプリ側の値もよしなにタイムゾーン解釈されるのか？」
- 「公開日（`Date` 型）をサーバー側の UTC で保存すると何が起きるのか？」

このノートでは、**SQL の DEFAULT 制約の仕様**、**Python の naive / aware の概念**、そして **SQLAlchemy と psycopg、PostgreSQL 間のタイムゾーン連携** を整理し、堅牢な日時設計のメンタルモデルを確立します。

---

## 1. server_default と値の受け渡しの真実

```python
created_at: Mapped[datetime] = mapped_column(
    DateTime(timezone=True),
    server_default=func.now(),
)
```

この定義に対して、アプリ側がどのような値を渡すかによって DB の挙動は大きく異なります。

### ① アプリ側から created_at を送らない（未指定にする）：【推奨・正解】

```python
recipe = Recipe(title="オムライス", cook_time_min=15, servings=2)
# created_at は引数に渡さない
```

- **挙動**: SQLAlchemy は発行する SQL の `INSERT` 句から `created_at` 列そのものを除外します。
- **発行 SQL**:
  ```sql
  INSERT INTO recipes (title, cook_time_min, servings) VALUES ('オムライス', 15, 2);
  ```
- **結果**: カラムが省略されているため、PostgreSQL 側の `DEFAULT now()` が発動し、**DB サーバーの現在時刻（UTC）が自動的に保存されます**。

---

### ② 【要注意】アプリ側から `created_at=None` を送る場合（ORM と SQL/Core の違い）

「`created_at` を `None` にしておけば、空扱いになって DB 側でデフォルト値を入れてくれるのでは？」という疑問に対する答えは、**ORM の通常 INSERT か、SQL / Core / UPDATE かによって挙動が異なります**。

#### パターン A: SQLAlchemy ORM の通常 INSERT の場合（実は `server_default` が発動する）

```python
recipe = Recipe(title="オムライス", created_at=None)  # ※型チェッカー上は Mapped[datetime] 違反
session.add(recipe)
session.commit()
```

- **挙動**: SQLAlchemy ORM の INSERT 組み立て処理（`orm/persistence.py`）では、**値が `None` のカラムを未指定と同じ扱いにしてスキップする**仕様になっています（`evaluates_none()` が無い場合）。そのため `server_default` を持つ `created_at` は INSERT 文から除外されます。
- **発行 SQL**:
  ```sql
  INSERT INTO recipes (title) VALUES ('オムライス') RETURNING id, created_at;
  ```
- **結果**: 結果的には DB 側の `DEFAULT now()` が発動して現在時刻が入ります（詳細は [sqlalchemy-model-instance-operation.md](./sqlalchemy-model-instance-operation.md) の 5 章を参照）。ただし、`Mapped[datetime]` に `None` を渡すのは型違反であり、後述の Core や UPDATE とは挙動が食い違うため、**意図的に `None` を渡す書き方は避けるべき**です。

#### パターン B: SQL の仕様・SQLAlchemy Core・`null()`・UPDATE の場合（エラーになる）

SQL の仕様上、**`DEFAULT`（`server_default`）が発動するのは「INSERT 文でそのカラム自体が指定されなかったとき」だけ** です。明示的に `NULL` が SQL として送信された場合、DB は「値がないからデフォルトを使おう」とは解釈せず、**「利用者が明示的に NULL を入れたがっている」** と解釈するため、NOT NULL 制約違反で落ちます。

実際に `NULL` が送信されてエラーになるのは次のケースです：

```python
from sqlalchemy import insert, null

# ① SQLAlchemy Core の insert().values(...) で明示的に None を渡す
session.execute(insert(Recipe).values(title="オムライス", created_at=None))

# ② ORM で明示的に SQL の NULL を指定する null() を使う
recipe = Recipe(title="オムライス", created_at=null())

# ③ 既存レコードの UPDATE 時に None を代入する
recipe.created_at = None
```

- **発行 SQL（INSERT の場合）**:
  ```sql
  INSERT INTO recipes (title, created_at) VALUES ('オムライス', NULL);
  ```
- **結果**: **`IntegrityError: null value in column "created_at" violates not-null constraint`（エラー）**

---

### ③ アプリ側で日時を指定して送る：【指定値が保存される】

```python
from datetime import UTC, datetime

custom_time = datetime(2025, 1, 1, 12, 0, tzinfo=UTC)
recipe = Recipe(title="オムライス", created_at=custom_time)
```

- **挙動**: 指定した日時がそのまま INSERT 文のパラメータにバインドされます。
- **発行 SQL**:
  ```sql
  INSERT INTO recipes (title, created_at) VALUES ('オムライス', '2025-01-01 12:00:00+00');
  ```
- **結果**: **`server_default` は無視され、アプリ側で指定した日時が保存されます**。（データ移行バッチなどで過去の作成日時をそのまま保持したい場合に利用されます）

---

> **FastAPI / Pydantic でのポイント**:
> API で新規作成を受け取るスキーマ（`RecipeCreate`）には、そもそも `created_at` フィールドを含めない設計にするのが鉄則です。クライアントから受け取らないことで、意図しない日時での上書きや型不整合、Core / UPDATE 経由でうっかり `NULL` が流れる事故を防げます。

---

## 2. 未公開と NULL 許容（`published_at` の挙動）

```python
published_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
```

レシピのように「作成時は非公開（下書き）で、後から公開される」カラムを扱う場合を考えます。

### ① `Mapped[datetime | None]` の効果
SQLAlchemy 2.0 では、型ヒントに `| None`（Optional）を付けると、自動的に **`nullable=True`（NULL 許容）** のカラム定義になります。
テーブル定義（DDL）には `NOT NULL` 制約が付きません。

### ② 未指定、または `None` を送ったときの挙動
このカラムには `default` も `server_default` も設定されていません。
- **ORM の通常 INSERT で未指定または `None` を渡した場合**: SQLAlchemy ORM は、デフォルト設定のないカラムに対して明示的に `NULL` を INSERT 文に含めます（`VALUES (..., NULL)`）。カラムが `nullable=True` のため、エラーにならず **安全に `NULL`** が入ります。
- **SQLAlchemy Core で未指定にした場合**: INSERT 句から除外され、DB 側のデフォルト動作として **自動的に `NULL`** が入ります。

いずれの場合も **「未指定でも、明示的に `None` を渡しても、安全に NULL で登録される」** という挙動になります。

### ③ エンドポイント関数から「公開（現在日時）」をセットする書き方

レシピを「公開」するエンドポイント（例: `PATCH /recipes/{id}` や `POST /recipes/{id}/publish`）の中で、`published_at` にサーバー側の現在日時を設定するには主に **2 つの書き方** があります。

#### パターン A: Python 側で UTC の aware 日時を渡す（推奨・FastAPI で扱いやすい）
```python
from datetime import UTC, datetime

# エンドポイントや CRUD 関数の中
recipe.published_at = datetime.now(UTC)
session.commit()
return recipe
```
- **挙動と注意点（expire の罠）**:
  - **デフォルト設定（`expire_on_commit=True`）の場合**: `session.commit()` 時に全属性が expire（破棄）されます。そのため `return recipe` で Pydantic に渡すと、レスポンス構築時に `recipe.published_at` を読もうとした瞬間に、裏で**暗黙の再クエリ（SELECT 文）**が走って DB から値を再取得します（※非同期セッション `AsyncSession` の場合は `MissingGreenlet` などのエラー原因になります）。
  - **`expire_on_commit=False` を設定している場合**: Python のメモリ上に代入した `datetime` オブジェクトがそのまま保持されるため、余計な再クエリや `session.refresh(recipe)` なしで安全に Pydantic に渡せます。
- **前提**: アプリサーバーの時計が NTP 等で正確に同期されていること。

#### パターン B: DB サーバー側の SQL 関数 `func.now()` を渡す
```python
from sqlalchemy import func

# エンドポイントや CRUD 関数の中
recipe.published_at = func.now()
session.commit()
session.refresh(recipe)  # ★ DB で生成された実際の日時を Python 側に再読み込みする
return recipe
```
- **特徴**: DB サーバー側の時計（PostgreSQL の `now()`）で確実に更新されます。
- **注意点**: `func.now()` は SQL 式オブジェクトのため、コミット直後の `recipe.published_at` はまだ Python の `datetime` ではなく SQL 式のままです。クライアントへレスポンスを返す前に **`session.refresh(recipe)`** を呼んで DB から実際の値を取得し直す必要があります。

> **`published_at` と `updated_at` の使い分け**:
> ここで紹介した `datetime.now(UTC)` の明示代入は、**`published_at` のように「公開ボタンを押した時」など必要なタイミングでアプリ側から明示的に日時を入れたいカラム**向けの書き方です。
> 一方、`updated_at` のようにレコード更新時に**自動で**現在日時を入れたいカラムでは、アプリ側で都度 `datetime.now(UTC)` を渡すのではなく、モデル定義に `onupdate=func.now()` を設定するのが推奨です。詳細は末尾の **「7. 発展・気づき：updated_at の更新機序（onupdate と server_onupdate の決定的な違い）」** を参照してください。

---

## 3. Date 型を「サーバー側の UTC」で扱うときの致命的な罠

「公開日（`published_on: Date`）もサーバー側の UTC で自動記録すればよいのでは？」という発想には、**タイムゾーンと日付型の深刻な罠** が潜んでいます。

### `Date` 型はタイムゾーン情報を持たない
PostgreSQL の `DATE` 型は、純粋に **「年月日（YYYY-MM-DD）」** だけを保持し、時刻やタイムゾーン情報を持ちません。

（また、pythonの `date` オブジェクトも、タイムゾーンの概念を持ちません。）

### 何が問題になるのか？（時差の罠）
仮に DB サーバーが UTC で動作しており、UTC 基準で今日の日付を取得（`CURRENT_DATE`）したとします。

- 日本標準時（JST）は **UTC より 9 時間進んでいます**（UTC = JST - 9時間）。
- 日本のユーザーが **「9月5日の朝 8:00（JST）」** にレシピを公開したとします。
- この瞬間、UTC では **「9月4日の 23:00」** です。
- サーバー（UTC）の今日の日付を取ると、**「9月4日」** が記録されてしまいます！

```
日本時間（JST）: [ 9月5日 08:00 ] ── 公開ボタンを押した！
UTC 時間        : [ 9月4日 23:00 ] ── サーバー側で CURRENT_DATE を取ると「9月4日」になる
```

日本のユーザーから見ると「今日（9/5）公開したはずなのに、公開日が昨日の日付（9/4）になっている」という不具合になります。

### 解決策：2 つのアプローチ

| アプローチ | 設計内容 | メリット・デメリット |
| :--- | :--- | :--- |
| **アプローチ A（推奨）**<br>`published_at`<br>(TIMESTAMPTZ) | 公開日ではなく **「公開日時」** として UTC で保持する。<br>`Mapped[datetime \| None] = mapped_column(DateTime(timezone=True))` | **◎ 最も安全・標準的**<br>DB には正確な瞬間（UTC）を保存し、フロントエンドが閲覧ユーザーの現地時間に合わせて「2026/09/05」と日付表示する。 |
| **アプローチ B**<br>`published_on`<br>(DATE) | どうしても日付型（Date）にしたい場合。<br>`Mapped[date \| None] = mapped_column(Date())` | **△ タイムゾーンの明示が必要**<br>サーバーの UTC 日付をそのまま使ってはいけない。アプリ側で対象タイムゾーン（JST など）を指定して `date` を生成して渡す必要がある。 |

---

## 4. Python のタイムゾーン（naive / aware）とドライバ（psycopg）の連携

「Python の `datetime` や `time` には、最初からタイムゾーン情報が入っているのか？」
「`timezone=True` にしておけば、アプリ側が適当に渡しても DB がよしなにタイムゾーン処理してくれるのか？」

この 2 点について、内部動作を見ていきます。

### ① Python 側の真実：デフォルトは「タイムゾーンなし（naive）」
Python の日時オブジェクトには 2 つの状態があります。

1. **naive（タイムゾーンなし）**: `tzinfo=None`
   - `datetime.now()` や `time(12, 0)` など、引数を指定せずに生成したもの。
   - どこの地域の時間なのかという情報を持っていません。
2. **aware（タイムゾーンあり）**: `tzinfo` にタイムゾーン情報が設定されている
   - `datetime.now(UTC)` や `time(12, 0, tzinfo=UTC)` など、**明示的に指定して初めて aware になります**。

※ なお、**`date` 型（年月日）にはそもそもタイムゾーンという属性・概念が存在しません**。

#### 各型のタイムゾーン対応状況

| Python 型 | タイムゾーン属性 (`tzinfo`) | デフォルトの生成動作 |
| :--- | :--- | :--- |
| `datetime.datetime` | **あり**（naive または aware） | `datetime.now()` は **naive** |
| `datetime.time` | **あり**（naive または aware） | `time(12, 0)` は **naive** |
| `datetime.date` | **なし**（概念自体が存在しない） | 常にタイムゾーンなし（年月日のみ） |

---

### ② `DateTime(timezone=True)` とドライバ（psycopg）の真実

> **Q. `DateTime()` のデフォルトは `timezone=False` なのか？**
> **はい、デフォルトは `timezone=False` です。**
> SQLAlchemy の定義は `DateTime(timezone: bool = False)` となっており、引数なしで `DateTime()` と書くと PostgreSQL ではタイムゾーンを持たない `TIMESTAMP WITHOUT TIME ZONE`（TIMESTAMP）になってしまいます。
> タイムゾーン付き（`TIMESTAMPTZ`）にするには、必ず明示的に **`DateTime(timezone=True)`** と指定する必要があります。

`DateTime(timezone=True)` と設定したとき、SQLAlchemy や psycopg は何をしているのでしょうか？

```
【Python 側】
  datetime オブジェクト
       │
   ① SQLAlchemy（bind_processor: なし / 素通り）
       │
  ── DBAPI 境界 ──
       │
   ② psycopg（型変換・バイナリ化）
       │
  ── ネットワーク ──
       │
   ③ PostgreSQL（TIMESTAMPTZ 列）
【DB 側】
```

Step 4-0 で学んだ通り、`DateTime` 型は SQLAlchemy の `bind_processor` を持たず、**素通り** します。
そして、ドライバ（psycopg）は **渡された Python オブジェクトの実際の状態だけを見て** バイト列に変換します。

#### パターン A: Python 側が aware (`tzinfo=UTC`) の場合【安全】
1. psycopg はオフセット情報（`+00:00`）を付与して PostgreSQL に送信します。
2. PostgreSQL は指定されたタイムゾーンを正しく認識し、UTC として内部保存します。

#### パターン B: Python 側が naive (`tzinfo=None`) の場合【危険】
1. psycopg はタイムゾーン情報なしのまま PostgreSQL に送信します。
2. PostgreSQL は `TIMESTAMPTZ` 型の列に naive な値が来ると、**「DB サーバー自身の現在タイムゾーン（セッションの `TimeZone` 設定）」であるとみなして UTC に変換してしまいます**。
3. 開発機（JST）と本番サーバー（UTC）で挙動が変わるなど、環境依存の時間ズレの温床になります。

> **核心**:
> `DateTime(timezone=True)` という指定は、**DB カラムを `TIMESTAMPTZ` にすること** と、**DB から読み出す（SELECT）ときに psycopg に aware datetime として復元させること** を保証するものであり、**「アプリ側から渡す naive な日時に勝手にタイムゾーンを付加してくれる魔法」ではありません**。
> アプリ側で日時を生成して渡す際は、**必ず aware datetime（`datetime.now(UTC)`）を渡す** 必要があります。

---

## 5. 補足：Python の `time` 型と DB の `TIMETZ`

Q.「Python の `time` 型にタイムゾーンの概念はあるのか？」
A. **あります。** `time(15, 30, tzinfo=UTC)` のように指定できます。

しかし、**実務のデータベース設計において、時刻だけのタイムゾーン付き型（PostgreSQL の `TIMETZ`）は原則として使いません**。

### なぜ `TIMETZ` は使われないのか？

日付（年月日）がないのにタイムゾーン情報だけがあっても、**「サマータイム（夏時間）の切り替え」** や **「日付変更線をまたぐ計算」** が正しく判定できないためです。

そのため、実務では以下のように使い分けるのが鉄則です：
- **「開店時間（10:00）」などの時刻**: タイムゾーンなしの `Time`（`TIME WITHOUT TIME ZONE`）
- **「何かが起きた特定の瞬間」**: 日付も含めた `DateTime(timezone=True)`（`TIMESTAMPTZ`）

---

## 6. まとめと推奨設計コード

以上の議論を踏まえた、`Recipe` モデルの推奨設計です。

```python
from datetime import datetime
from sqlalchemy import DateTime, func
from sqlalchemy.orm import Mapped, mapped_column

class Recipe(Base):
    __tablename__ = "recipes"

    # ... その他のカラム ...

    # ① 公開日時:
    # ・未公開時は空（NULL）にするため Mapped[datetime | None]
    # ・時差の狂いを避けるため Date ではなく DateTime(timezone=True)
    # ・アプリ側で渡さなくても、None を渡しても安全に NULL が入る
    published_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True),
    )

    # ② 作成日時:
    # ・DB サーバー側の現在時刻を自動入力（server_default=func.now()）
    # ・onupdate を付けないことで初回 INSERT 時のみ自動設定される
    # ・アプリ側からは値を渡さない（キー自体を除外する）
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        server_default=func.now(),
    )
```

### 心に留めておくべき 4 大原則
1. **SQL の `DEFAULT`（`server_default`）は INSERT 文からカラムが省略された時だけ動く**。ORM の通常 INSERT では `None` も未指定扱いとなり `server_default` が効くが、Core の `values(created_at=None)` や ORM の `null()`・UPDATE 時の `None` 代入では明示的 `NULL` となり NOT NULL 制約違反で落ちる（基本は未指定にする）。
2. **日付単体（`Date`）を UTC で扱うと日付ズレが起きる**。瞬間を記録するなら `DateTime(timezone=True)` にして表示側で現地時間に直す。
3. **Python で日時を作る時は常に aware（`UTC`）にする**。SQLAlchemy / psycopg は naive datetime にタイムゾーンを勝手に補完してはくれない。
4. **`onupdate` は DB 制約ではなく SQLAlchemy の自動 SET 注入**。PostgreSQL で自前トリガーを用意しない限り、`server_onupdate` ではなく `onupdate=func.now()` を使う。

---

## 7. 発展・気づき：updated_at の更新機序（onupdate と server_onupdate の決定的な違い）

`Recipe` モデルの `updated_at` の定義でよく見られるのが、次のような書き方です。

```python
# ✕ 動かない書き方（PostgreSQL で自動更新されない）
updated_at: Mapped[datetime | None] = mapped_column(
    DateTime(timezone=True),
    server_onupdate=func.now(),
)
```

「`server_onupdate` を指定したのに、レコードを更新しても `updated_at` が更新されないのはなぜか？」
「そもそも `onupdate` は DB 側に制約やトリガーを作るのか？ それとも SQLAlchemy が自動で命令を送っているのか？」

この疑問と動作機序を整理します。

### ① 結論：onupdate は DB 制約ではなく「SQLAlchemy が UPDATE 文に SET 句を差し込む」仕組み

疑問に対する結論として、**まさにその通りです。DB 側に制約やトリガーを作るのではなく、SQLAlchemy 側が UPDATE 時に自動的に `SET updated_at = now()` という命令を差し込んで発行しています**。

#### 動作機序（裏側で何が起きているか）
1. アプリ側で `recipe.title = "新しいタイトル"` のようにモデルの属性を変更して `session.commit()` を呼ぶ。
2. SQLAlchemy は変更検知（Unit of Work）により、`recipes` テーブルに対する `UPDATE` 文を組み立てる。
3. カラムに `onupdate=func.now()` が指定されていると、SQLAlchemy は **発行する UPDATE 文の SET 句に、自動的に `updated_at = now()` を追加して DB に送信する**。

```sql
-- 実際に発行される SQL
UPDATE recipes
SET title = '新しいタイトル',
    updated_at = now()   -- ★ SQLAlchemy が自動で差し込んだ命令！
WHERE recipes.id = 1;
```

このように、**Python/SQLAlchemy レベルのフック処理** として SQL 式を自動注入するのが `onupdate` です。
そのため、DB 側にトリガーなどの特別な設定がなくても、SQLAlchemy 経由の更新であれば確実に最新時刻に更新されます。

---

### ② server_onupdate の真実（なぜ PostgreSQL で動かないのか）

では、`server_onupdate` は何をしているのでしょうか？

- **`server_onupdate` の本質**:
  これは DB 側に命令を生成するものではなく、**「このカラムは DB 側のトリガー等によって自動更新されるカラムだから、UPDATE 後に SQLAlchemy 側で値を再読み込み（リフレッシュ）してね」と SQLAlchemy に教えるための “マーカー（通知フラグ）”** に過ぎません。
- **PostgreSQL の仕様**:
  MySQL には `ON UPDATE CURRENT_TIMESTAMP` というカラム定義構文がありますが、**PostgreSQL にはそのような構文（DDL）が存在しません**。
  PostgreSQL で DB レベルの自動更新を行うには、自前で `CREATE FUNCTION` と `CREATE TRIGGER` を書いてテーブルに仕込む必要があります。
- **結果**:
  DB 側にトリガーを作っていない状態で `server_onupdate` だけを指定しても、
  1. DDL（CREATE TABLE）には何も出力されない
  2. SQLAlchemy 側からも `updated_at = now()` は送られない
  という状態になり、**結果として誰も更新してくれず、値が永久に変わらない** という落とし穴にハマります。

---

### ③ default / server_default と onupdate / server_onupdate の対比

この関係性をマトリクスで整理すると、メンタルモデルが一気にクリアになります。

| タイミング | アプリ/SQLAlchemy 側で実行<br>（DB 側には何も作らない） | DB 側で実行<br>（DDL に DEFAULT やトリガーが必要） |
| :--- | :--- | :--- |
| **INSERT 時**<br>（新規作成） | **`default=...`**<br>SQLAlchemy が INSERT 文に値を自動付加する | **`server_default=func.now()`**<br>DDL に `DEFAULT now()` が定義され、DB が補完する |
| **UPDATE 時**<br>（更新） | **`onupdate=func.now()`**<br>SQLAlchemy が UPDATE 文に `now()` を自動付加する | **`server_onupdate=...`**<br>DB 側に事前定義されたトリガーの存在を ORM に通知する |

---

### ④ updated_at の推奨設計コード

`updated_at` を正しく運用するには、**「新規作成時」** と **「更新時」** の両方を考慮します。

```python
updated_at: Mapped[datetime | None] = mapped_column(
    DateTime(timezone=True),
    server_default=func.now(),  # ① 初回 INSERT 時: DB 側で現在時刻を初期設定
    onupdate=func.now(),        # ② UPDATE 時: SQLAlchemy が自動で now() を送る
)
```

- **初回 INSERT 時**: `server_default=func.now()` により、DB 側で自動的に作成日時と同じ初期値が入ります（※未更新であることを明示するために初回は NULL のままにしたい仕様であれば `server_default` は省略します）。
- **UPDATE 時**: `onupdate=func.now()` により、いずれかのカラムが更新された際に SQLAlchemy が自動で最新の `now()` を DB へ送信します。

