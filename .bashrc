# ~/.bashrc: 対話モードの bash 起動時に読み込まれる設定ファイル
# （docker-compose.yml で ./.bashrc:/home/node/.bashrc としてマウントされる前提のため、
#  Debian 既定の .bashrc が担っていた基本設定も含めて単体で完結させている）

# 非対話シェル（スクリプト実行や scp 等）では何もせず終了する
case $- in
    *i*) ;;
      *) return;;
esac

# コマンド実行ごとにウィンドウサイズを確認し、LINES / COLUMNS を更新する
shopt -s checkwinsize

# ============================================================
# 補完 (Dockerfile で入れた bash-completion を読み込む)
# ============================================================
if ! shopt -oq posix; then
    if [ -f /usr/share/bash-completion/bash_completion ]; then
        . /usr/share/bash-completion/bash_completion
    elif [ -f /etc/bash_completion ]; then
        . /etc/bash_completion
    fi
fi

# ============================================================
# プロンプト (Git ブランチ表示付き / 外部ツール不要)
#   user@host:path (branch) $
#     user = 緑, host = シアン, path = 青, branch = 黄
# ============================================================
__git_branch() {
    local b
    b=$(git symbolic-ref --short HEAD 2>/dev/null || git rev-parse --short HEAD 2>/dev/null)
    if [ -n "$b" ]; then
        printf ' (%s)' "$b"
    fi
}

PS1='\[\033[32m\]\u\[\033[0m\]@\[\033[36m\]\h\[\033[0m\]:\[\033[34m\]\w\[\033[33m\]$(__git_branch)\[\033[0m\] \$ '

# ============================================================
# 履歴 (command-history ボリュームに永続化)
# ============================================================
export HISTFILE=/commandhistory/.bash_history
HISTSIZE=10000
HISTFILESIZE=10000
HISTCONTROL=ignoreboth:erasedups   # 先頭空白・直前重複を無視、履歴内の重複も除去
shopt -s histappend                # 終了時に上書きせず追記する
# コマンド実行ごとに履歴ファイルへ即追記 & 他ターミナルの履歴を取り込む
PROMPT_COMMAND="${PROMPT_COMMAND:+$PROMPT_COMMAND; }history -a; history -n"

# ============================================================
# 色付け & alias
# ============================================================
if [ -x /usr/bin/dircolors ]; then
    test -r ~/.dircolors && eval "$(dircolors -b ~/.dircolors)" || eval "$(dircolors -b)"
fi

alias ll='ls -la --color=auto'
alias la='ls -A --color=auto'
alias ls='ls --color=auto'
alias grep='grep --color=auto'
alias gs='git status'
alias gb='git branch'
alias gl='git log --oneline --graph --decorate -20'
