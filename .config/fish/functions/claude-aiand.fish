function claude-aiand --wraps claude --description "Claude Code on ai& (same ~/.claude profile, settings overlay)"
    # The overlay holds no key: its apiKeyHelper reads ~/.config/aiand/api-key
    # (mode 600, outside this repo).
    set -l key_file $HOME/.config/aiand/api-key
    if not test -s $key_file
        echo "claude-aiand: no ai& key in $key_file" >&2
        return 1
    end
    command claude --settings $HOME/.claude/settings.aiand.json $argv
end
