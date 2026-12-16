function claude-inco --wraps claude --description "Claude Code on Inco (same ~/.claude profile, settings overlay)"
    # The overlay holds no key: its apiKeyHelper reads ~/.config/inco/api-key
    # (mode 600, outside this repo).
    set -l key_file $HOME/.config/inco/api-key
    if not test -s $key_file
        echo "claude-inco: no Inco key in $key_file" >&2
        return 1
    end
    command claude --settings $HOME/.claude/settings.inco.json $argv
end
