import logging

import psycopg.errors
from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from sqlalchemy.exc import IntegrityError
from starlette.exceptions import HTTPException

logger = logging.getLogger(__name__)

# DB の制約に違反したときに返すもの。
# 制約名は app/models/base.py の naming_convention に従って自動生成される。
# ※ NOT NULL 違反は通常 constraint_name が None になる（アプリ側バグ想定のため 500 のままにする）。
CONSTRAINT_RESPONSES: dict[str, tuple[int, str]] = {
    # UNIQUE 制約
    "uq_users_email": (409, "そのメールアドレスはすでに登録されています"),
    "uq_recipes_user_id_title": (409, "同じタイトルのレシピがすでに登録されています"),
    "uq_steps_recipe_id_step_no": (409, "同じ手順番号がすでに登録されています"),
    "uq_ingredients_name": (409, "その材料名はすでに登録されています"),
    "uq_tags_name": (409, "そのタグ名はすでに登録されています"),
    # FOREIGN KEY 制約（ondelete="RESTRICT" など）
    "fk_recipe_ingredients_ingredient_id_ingredients": (
        409,
        "レシピで使用中の材料は削除できません",
    ),
    # CHECK 制約
    "ck_recipes_servings_gte": (422, "人数は1以上で指定してください"),
    "ck_recipes_cook_time_gte": (422, "調理時間は1分以上で指定してください"),
    "ck_recipe_ingredients_quantity_gt": (422, "分量は0より大きい値で指定してください"),
}


def _lookup_constraint(exc: IntegrityError) -> tuple[int, str] | None:
    """違反した制約名に対応する (ステータスコード, メッセージ) を返す。未対応なら None。"""
    orig = exc.orig
    # exc.orig は None や別ドライバの例外になることがあるので、以下のチェックは必要。
    # orig は original（元の例外）の略。DB ドライバの例外を、SQLAlchemy が自前の
    # 例外（IntegrityErrorなど）でラップして投げ直す際、ラップ前の元のドライバ例外を
    # 保持しておくための、SQLAlchemy が独自に定義し、加えた属性。
    if not isinstance(orig, psycopg.errors.IntegrityError):
        return None
    constraint_name = orig.diag.constraint_name
    if constraint_name is None:
        return None
    return CONSTRAINT_RESPONSES.get(constraint_name)


"""
JSONResponse(
    content,                 # 必須。JSON にする中身。これ以外は省略可
    status_code=200,
    headers=None,            # 追加したいヘッダーの dict
    media_type=None,         # 既定は "application/json"
    background=None,         # BackgroundTask(レスポンス送信後に走らせる処理)
)
注意： content は、json.dumps にそのまま渡されるので、
dict / list / str / int / bool / None など標準で JSON にできる値に限られる。
(datetime型 や Pydantic モデルをそのまま入れるとエラー）
"""


def register_error_handlers(app: FastAPI) -> None:
    # FastAPI / Starlette 本体自体は基本的に 5xx の HTTPException
    # は投げないので、このように広く拾って問題ない。
    @app.exception_handler(HTTPException)
    async def http_exception_handler(
        request: Request,
        exc: HTTPException,
    ):
        return JSONResponse(
            # headers, status_code, detail は HTTPExceptionにも、APIException
            # にも両方に必ずあることが保証されているので、exc.xxx で直接アクセスしている。
            headers=exc.headers,
            status_code=exc.status_code,
            content={
                "error": {
                    "code": getattr(exc, "code", "HTTP_ERROR"),
                    "message": exc.detail,
                    "details": getattr(exc, "details", {}),
                }
            },
        )

    @app.exception_handler(RequestValidationError)
    async def validation_error_handler(
        request: Request,
        exc: RequestValidationError,
    ):
        return JSONResponse(
            status_code=422,
            # exc.errors() について:
            # 1. 戻り値: 各エラー情報を持つ「辞書のリスト（list[dict]）」。
            # 各 dict に "loc", "msg", "type" などが含まれる。
            # 2. FastAPI の独自ラップ: Pydantic のエラーに HTTP の出所
            # （"body", "query" 等）を付加して再ラップしたもの。
            # 3. 属性直接ではなくメソッドになっている理由:
            #    - 本家 Pydantic の呼び出し方（.errors()）と形を合わせているため。
            #    （本家 Pydantic では引数でカスタマイズできるが、FastAPI 側では
            #     カスタマイズできず、内部の _errors を返す仕様で固定）
            content={
                "error": {
                    "code": "VALIDATION_ERROR",
                    "message": "Please check your input.",
                    # loc の先頭は "body" / "query" などの出所なので落とし、残りをつないで項目名にする
                    # もし、"details": exc.errors() のようにシンプルに書くと、フロント側のパースの手間が増える
                    "details": {
                        ".".join(str(part) for part in error["loc"][1:]): error["msg"]
                        for error in exc.errors()
                    },
                }
            },
        )

    @app.exception_handler(IntegrityError)
    async def integrity_error_handler(
        request: Request,
        exc: IntegrityError,
    ):
        known = _lookup_constraint(exc)

        if known is None:
            # 表に無い違反は、アプリ側で防げていないバグ。利用者には直せないので 500。
            # 原因は exc ごとログに残す。str(exc) には parameters（secret_memo
            # を含む）が入っているため、応答には絶対に載せない。
            logger.error("未対応の IntegrityError", exc_info=exc)
            return JSONResponse(
                status_code=500,
                content={
                    "error": {
                        "code": "INTERNAL_ERROR",
                        "message": "An internal server error occurred.",
                        "details": {},
                    }
                },
            )

        status_code, message = known
        return JSONResponse(
            status_code=status_code,
            content={
                "error": {
                    "code": "constraint_violation",
                    "message": message,
                    "details": {},
                }
            },
        )

    # Starlette は exception_handlers の中で Exception と 500 だけを特別扱いし、
    # 他のハンドラとは別の場所（最外層のミドルウェア）に据えます
    @app.exception_handler(Exception)
    def exception_handler(
        request: Request,
        exc: Exception,
    ):
        # exc_info に例外オブジェクト exc を渡すことで、メッセージ文字列だけでなく
        # スタックトレース、例外のクラス名、例外のメッセージ などもまとめて
        # ログに出力されるようにしている。
        # 逆に、exc_info を付けないと、メッセージの１行しか表示されない。
        logger.error("Unhandled exception occurred", exc_info=exc)
        return JSONResponse(
            status_code=500,
            content={
                "error": {
                    "code": "INTERNAL_ERROR",
                    "message": "An internal server error occurred.",
                    "details": {},
                }
            },
        )
