# このアプリは、backend/で fastapi dev や fastapi run を実行する
# ことを前提としている。これらのコマンドはこの階層を基準に、決められた順序
# (main.py → app.py → app/main.py などの候補リスト順)で階層をたどり、
# このアプリの場合には、app/main.py を発見する。
# その後、この階層から __init__.py の有無を親にのぼりながら検証すること
# により、結果的に backend/ がアプリのルートディレクトリだと決定され、
# sys.path に登録される。
# (また、同時に、Uvicorn に渡す文字列（app.main:app など）を完成させる。)
# 以上により、app/ は一つのパッケージとして認識され、そこに含まれる、
# 各モジュールの __name__ 属性の値は app. から始まる文字列に決定される。
# そして、各モジュールで getLogger(__name__) と書く慣例により、
# logging の階層がモジュール階層と一致する。
import logging.config

from app.core.config import get_settings


def setup_logging():

    logging_config = {
        "version": 1,
        # disable_existing_loggers: True に設定すると、dictConfigが実行された時点で既に存在していたロガー
        # （例：fastapi や sqlalchemy など）の disabled という内部的なフラグが True に設定されます。
        # このフラグが True になったロガーは、ログレベルに関係なく、すべてのログメッセージを破棄します。
        # これは、エラー（ERROR）や致命的な（CRITICAL）レベルのログであっても機能しなくなる。
        # つまり、単にレベル設定を無効化するというものではなく、ロガーの機能そのものを完全に停止させるという強力な設定
        # デフォルト値は True
        "disable_existing_loggers": False,
        # 実際の出力では、まず、以下のフォーマットに従って１行目を作り、さらに、exc_info が渡されて
        # いる場合、自動で改行を入れてスタックトレース・例外クラス名・例外メッセージを連結 する
        "formatters": {
            "default": {
                # name には、その logger の __name__ が入る
                "format": "%(asctime)s - %(name)s:%(funcName)s:%(lineno)d - %(levelname)s - %(message)s",
                "datefmt": "%Y-%m-%d %H:%M:%S",
            },
        },
        "handlers": {
            "console": {
                "class": "logging.StreamHandler",
                "level": "DEBUG",
                "formatter": "default",
            },
        },
        # 以下は、「どんなログが来たら、どこへ、どういうフォーマットで書き込むか」という中央管理局・パイプラインを作っている
        "loggers": {
            # ルートロガー: アプリで使われている全てのロガーに対し、どのレベル以上のログが受付け可能か、というグローバルな設定
            # 実質的に、全てのライブラリ内に設定されている、全てのロガーのログ受付レベルを'WARNING'にしている。
            "": {
                "level": "WARNING",
                "handlers": ["console"],
            },
            # 自分のアプリ(app階層)だけを「特別扱い」する設定（例外）。fastapi dev コマンドを必ず backend/ で実行する
            # という前提、つまり　backend/ が sys.path に含まれるという前提なので、"app"は必ずパッケージになる。
            # ルートの設定を上書きし、'DEBUG'レベルまで詳細なログを許可。
            # ハンドラは設定せず、ログをルートに伝播させて処理を任せる。(propagate の設定はデフォルトで True)
            "app": {
                "level": "DEBUG",
            },
            # 環境変数 SQL_ECHO に応じて SQL ログの出力レベルを切り替える
            # - DEBUG  : SQL文とパラメータに加え、取得結果（全行データ）まで詳細に出力 -> 必要ない
            # - INFO   : 発行されたSQL文とパラメータを出力
            # - WARNING: 通常のSQL文は出力せず警告・エラーのみ
            "sqlalchemy.engine": {
                "level": "INFO" if get_settings().sql_echo else "WARNING",
                "handlers": ["console"],
                "propagate": False,
            },
            # サーバーの起動・停止やライフサイクル、サーバーエラー等の稼働ログ
            "uvicorn": {
                "level": "INFO",
                "handlers": ["console"],
                "propagate": False,
            },
            # クライアントからのHTTPリクエスト（アクセス）ごとのログ
            "uvicorn.access": {
                "level": "INFO",
                "handlers": ["console"],
                "propagate": False,
            },
        },
    }

    # dictConfig 実行時、設定辞書に書いた "app" などのロガーがメモリ上に生成・設定される。
    # （なお、ルートロガー "" だけは import logging の時点で既に自動生成済みで、ここで設定が上書きされる）
    logging.config.dictConfig(logging_config)

    # このモジュール自体の __name__ の値は、 "app.core.logging_config" になる。
    # よって、以下のコードで、同名のloggerがインスタンス化される
    logger = logging.getLogger(__name__)
    # この後、以下のように設定を追加することは可能。その必要はないが一応。。
    # logger.setLevel(logging.INFO)  # レベルを設定
    # logger.addHandler(my_custom_handler)  # ハンドラを追加
    # logger.propagate = False  # 伝播をオフにする
    logger.info(f"Logging configuration completed. Module __name__: {__name__}")


"""
sys.path には、通常、以下の優先順位（先頭から探索される順）でパスが入る:
1. 実行したスクリプトのディレクトリ（または対話モード・-c 実行時のカレントディレクトリ CWD)
2. 環境変数で指定した PYTHONPATH
3. 標準ライブラリ（Python 本体に同梱の公式モジュール置き場: logging, json 等 → Python 本体の lib/python3.x/）
4. 外部ライブラリ（uv add / pip install で追加したパッケージ置き場: fastapi 等 → .venv/lib/python3.x/site-packages/）

なお、fastapi dev や fastapi run コマンドを実行すると、コマンド内の実装により、
このファイルの冒頭に記述されている方法で、プロジェクトの基準ディレクトリが特定され、
これが、sys.path の先頭（インデックス 0)に自動的に追加される。
"""

"""
1. 大前提として、logging.getLogger() の引数には好きな文字列を渡せる。
2. ただし、ロギングシステムは、この文字列内のドットを手がかりにして自動的に親子関係（階層ツリー）を構築するという仕組みを持っている。つまり、ドット（.）で階層を作る。
3. よって、通常は __name__ をこの文字列に"流用"する:
モジュールの __name__ がまさに「ドット区切りの文字列（例: src.config)」であるため、これを渡すだけで名前決めの手間なく、ディレクトリ構造と一致したロガーの階層ツリーを簡単に自動生成できる。
"""
