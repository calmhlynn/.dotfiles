# Log each interactive command with its directory, exit code and duration for the daily review.
# Like the shell history, commands that start with a space are left out.
(( ${+functions[_daily_precmd]} )) && return
zmodload zsh/datetime
autoload -Uz add-zsh-hook

typeset -g _daily_log="${XDG_STATE_HOME:-$HOME/.local/state}/rex-daily/commands.tsv"
[[ -e $_daily_log ]] || (umask 077; mkdir -p "${_daily_log:h}" && : >> "$_daily_log")

_daily_preexec() {
    [[ $1 == ' '* ]] && return
    typeset -g _daily_command=$1 _daily_dir=$PWD _daily_started=$EPOCHREALTIME
}

_daily_precmd() {
    local code=$? command=${_daily_command//[$'\t\n']/ }
    [[ -n $command ]] || return 0
    printf '%.0f\t%.1f\t%d\t%s\t%s\t%s\n' "$_daily_started" $((EPOCHREALTIME - _daily_started)) \
        "$code" "${REX_BLOCK: -6}" "${_daily_dir//[$'\t\n']/ }" "$command" >> "$_daily_log" 2>/dev/null
    _daily_command=
}

add-zsh-hook preexec _daily_preexec
add-zsh-hook precmd _daily_precmd
