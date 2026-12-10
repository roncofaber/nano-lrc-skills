#!/bin/bash
set -u
src="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
usage="usage: install.sh [--check | --uninstall | --personal]
Links every skill of this checkout into ~/.claude/skills (and \$CLAUDE_CONFIG_DIR/skills when set) and ~/.agents/skills,
and its commands (bin/) into ~/.local/bin.
  --check      list what would change; exit 1 if anything would
  --uninstall  remove only the links that point into this checkout
  --personal   create your own \$USER-lrc skill from templates/personal-lrc to fill in (never overwrites)"
mode=install
case "${1:-}" in
    "") ;;
    --check) mode=check ;;
    --uninstall) mode=uninstall ;;
    --personal) mode=personal ;;
    -h|--help) echo "$usage"; exit 0 ;;
    *) echo "$usage" >&2; exit 2 ;;
esac
pending=0

if [[ $mode == personal ]]; then
    name="$(tr '[:upper:]_' '[:lower:]-' <<< "$USER")-lrc"
    dir="$HOME/.agents/skills/$name"
    if [[ -e $dir ]]; then
        echo "$dir exists; leaving it alone"
    else
        mkdir -p "$dir"
        sed "s/USERNAME/$USER/g; s/^name: .*/name: $name/" "$src/templates/personal-lrc/SKILL.md" > "$dir/SKILL.md"
        echo "created $dir/SKILL.md: replace its TODO lines"
    fi
    mkdir -p "$HOME/.claude/skills"
    [[ -e "$HOME/.claude/skills/$name" ]] || ln -s "$dir" "$HOME/.claude/skills/$name"
    exit 0
fi

act() {
    pending=1
    if [[ $mode == check ]]; then echo "would $1"; else echo "$1"; fi
}

# sync TARGET_DIR ITEM...: link each item into TARGET_DIR under its own name; drop our links whose item is gone
sync() {
    local target=$1 link item dest current
    shift
    if [[ $mode == uninstall ]]; then
        for link in "$target"/*; do
            [[ -L "$link" && "$(readlink "$link")" == "$src/"* ]] || continue
            act "remove $link"
            rm "$link"
        done
        return 0
    fi
    [[ $mode == check ]] || mkdir -p "$target"
    for link in "$target"/*; do
        [[ -L "$link" && "$(readlink "$link")" == "$src/"* && ! -e "$link" ]] || continue
        act "remove stale $link"
        [[ $mode == check ]] || rm "$link"
    done
    for item in "$@"; do
        dest="$target/$(basename "$item")"
        current="$(readlink "$dest" 2>/dev/null || true)"
        if [[ "$current" == "$item" ]]; then
            continue
        elif [[ -L "$dest" && "$current" == "$src/"* ]]; then
            act "relink $dest"
            [[ $mode == check ]] || ln -sfn "$item" "$dest"
        elif [[ -e "$dest" || -L "$dest" ]]; then
            echo "skip $dest: exists and is not from $src"
        else
            act "link $dest"
            [[ $mode == check ]] || ln -s "$item" "$dest"
        fi
    done
}

skills=()
for skill in "$src"/skills/*/ "$src"/workflows/*/; do
    [[ -f "$skill/SKILL.md" ]] && skills+=("${skill%/}")
done
targets=("$HOME/.claude/skills" "$HOME/.agents/skills")
# Claude Code reads skills from its config dir, which CLAUDE_CONFIG_DIR moves; skip it when it resolves to a target already
if [[ -n ${CLAUDE_CONFIG_DIR:-} ]]; then
    cc="$CLAUDE_CONFIG_DIR/skills" dup=0
    for t in "${targets[@]}"; do [[ "$(readlink -f "$cc")" == "$(readlink -f "$t")" ]] && dup=1; done
    (( dup )) || targets+=("$cc")
fi
for target in "${targets[@]}"; do
    sync "$target" "${skills[@]}"
done
tools=("$src"/bin/*)
[[ -e ${tools[0]} ]] || tools=()
sync "$HOME/.local/bin" ${tools[@]+"${tools[@]}"}
if [[ $mode == install && ":$PATH:" != *":$HOME/.local/bin:"* ]]; then
    echo "note: add ~/.local/bin to PATH for the lrc-* commands"
fi

[[ $mode == check ]] && exit $pending
exit 0
