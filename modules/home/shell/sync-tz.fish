function __sync_tz --on-variable PWD
    set -l tz (command git config --get user.timezone 2>/dev/null)
    if test -n "$tz"
        set -gx TZ $tz
    else if set -q TZ
        set -e TZ
    end
end
__sync_tz
