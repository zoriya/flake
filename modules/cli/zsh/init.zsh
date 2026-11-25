# This speeds up pasting w/ autosuggest
# https://github.com/zsh-users/zsh-autosuggestions/issues/238
pasteinit() {
	OLD_SELF_INSERT=${${(s.:.)widgets[self-insert]}[2,3]}
	zle -N self-insert url-quote-magic # I wonder if you'd need `.url-quote-magic`?
}
pastefinish() {
	zle -N self-insert $OLD_SELF_INSERT
}
zstyle :bracketed-paste-magic paste-init pasteinit
zstyle :bracketed-paste-magic paste-finish pastefinish
# https://github.com/zsh-users/zsh-autosuggestions/issues/351
ZSH_AUTOSUGGEST_CLEAR_WIDGETS+=(bracketed-paste)

# ^Z when a job is suspended runs it in the foreground.
foreground() {
	fg
}
zle -N foreground
bindkey '^Z' foreground

(whence -w run-help | grep -q alias) && unalias run-help
autoload run-help

autoload edit-command-line
zle -N edit-command-line
bindkey '^Xe' edit-command-line

# Allow customization per client.
[[ -f ~/.config/zsh/custom.zsh ]] && source ~/.config/zsh/custom.zsh



push() {
	if [[ -z "$1" ]]; then
		git push
		return
	fi
	git add -A && git commit -m "$*" && git push
}

nixify() {
	local root=$PWD work=$PWD
	if [[ -e .wsp-root ]]; then
		work=$PWD/default
	elif [[ -e ${PWD:h}/.wsp-root ]]; then
		root=${PWD:h}
	fi

	if [[ ! -e $work/shell.nix ]]; then
		cat > $work/shell.nix <<'EOF'
{pkgs ? import <nixpkgs> {}}:
pkgs.mkShell {
  packages = with pkgs; [

  ];
}
EOF
	fi
	if [[ ! -e $root/.envrc ]]; then
		if [[ $work == $root ]]; then
			echo "use nix" > $root/.envrc
		else
			echo "use nix ./${work:t}/shell.nix" > $root/.envrc
		fi
	fi
	direnv allow $root
}

flakify() {
	local root=$PWD work=$PWD
	if [[ -e .wsp-root ]]; then
		work=$PWD/default
	elif [[ -e ${PWD:h}/.wsp-root ]]; then
		root=${PWD:h}
	fi

	if [[ ! -e $work/flake.nix ]]; then
		nix flake new -t github:nix-community/nix-direnv $work
		[[ $work == $root ]] || rm -f $work/.envrc
	fi
	if [[ ! -e $root/.envrc ]]; then
		if [[ $work == $root ]]; then
			echo "use flake" > $root/.envrc
		else
			echo "use flake path:./${work:t}" > $root/.envrc
		fi
	fi
	direnv allow $root
}

dotenv() {
	DOTENV=".env"
	if [[ $1 == "-f" ]]; then
		DOTENV=$2
		shift
		shift
	fi

	if [[ -z $* ]]; then
		set -a && source $DOTENV && set +a
	else
		(set -a && source $DOTENV && set +a && $*)
	fi
}

touchp() {
	mkdir -p "$(dirname "$1")" && touch "$1"
}

s() {
	jj st 2>/dev/null
	if [[ $? -ne 0 ]]; then
		git status 2>/dev/null
	fi
	if [[ $? -ne 0 ]]; then
		gfold
	fi
}

jpr() {
	if [[ -z "$1" || "$1" == "-h" || "$1" == "--help" ]]; then
		cat <<'EOF'
Usage: jpr <branch> [revision]

Rebase a revision onto trunk and push it as a named bookmark.

Arguments:
  branch     Name of the bookmark to create/update and push.
  revision   Revision to rebase and push (default: @-, the parent of @).
EOF
		return 1
	fi

	local rev="${2:-@-}"
	jj git fetch
	jj rebase -o 'trunk()' -s "$rev"
	jj git push --named "$1=$rev"
}

# keep yq's output in yaml & colorizes it
yq() {
	# if `-r` is in the arguments, do not add the -Y flag because it breaks yq.
	if ! (( $argv[(I)-r] )); then
		argv+=(-Y)
	fi
	command yq "${argv[@]}" | bat -ppl yaml
}

kgy() {
	kubectl get -o yaml "$@" | yq 'if .kind == "Secret" then .stringData = (.data | with_entries(.value |= @base64d)) else . end'
}
_kgy() {
	words="kubectl get -o yaml ${words[@]:1}"
	_kubectl
}
compdef _kgy kgy

kubectl-top-ephemeral() {
	(
		echo "Namespace  Pod  Ephemeral-used"
		for i in $(kubectl get node -o=jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}'); do
			kubectl get --raw "/api/v1/nodes/$i/proxy/stats/summary" | jq -r '.pods[]| [ .podRef.namespace, .podRef.name, ."ephemeral-storage".usedBytes ]|@tsv'
		done
	) | column -t | (read -r; printf "%s\n" "$REPLY"; sort -rn -k3) | head -21
}


proxy() {
	if [[ $# -lt 2 || $# -gt 3 ]]; then
		echo "usage: proxy <dns> <port> [remote-port]" >&2
		echo "  remote-port defaults to 80 (http on <dns>.tun.sdg.moe)" >&2
		echo "  any other remote-port is a tcp alias: ssh -J tun.sdg.moe -p <remote-port> <dns>" >&2
		return 1
	fi
	ssh -R "$1:${3:-80}:localhost:$2" tun.sdg.moe
}

alias copyfile="osc copy"
copypath() {
	local file="${1:-.}"
	[[ $file = /* ]] || file="$PWD/$file"
	print -n "${file:a}" | osc copy || return 1
}
