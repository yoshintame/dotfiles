set -q __fish_cache_dir; or set -Ux __fish_cache_dir $XDG_CACHE_HOME/fish

set -gx PATH node_modules/.bin $PATH

set -gx grc_plugin_ignore_execs ls

function __sync_tz --on-variable PWD
    set -l tz (command git config --get user.timezone 2>/dev/null)
    if test -n "$tz"
        set -gx TZ $tz
    else if set -q TZ
        set -e TZ
    end
end
__sync_tz
