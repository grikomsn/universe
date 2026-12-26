function npm-globals-restore --description 'install Npmfile packages missing from the default fnm node'
    # npm globals belong to one Node version, so a new default starts with none.
    type -q fnm; or return 0
    set -l npmfile (path resolve $__fish_config_dir)/../../Npmfile
    test -f $npmfile; or return 0

    set -l root (fnm exec --using=default npm root --global 2>/dev/null)
    if test -z "$root"
        echo 'npm-globals-restore: no default fnm node' >&2
        return 1
    end

    set -l missing
    for pkg in (string match -rv '^\s*(#|$)' <$npmfile)
        test -e $root/$pkg/package.json; or set -a missing $pkg
    end
    set -q missing[1]; or return 0

    echo "restoring npm globals: $missing"
    # npm 12 blocks install scripts by default; these need postinstall to link their native binary
    fnm exec --using=default npm install --global --allow-scripts=agent-browser,agent-desktop $missing@latest
end
