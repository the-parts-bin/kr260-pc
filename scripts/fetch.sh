#!/bin/sh
# Fetch the third-party material listed in scripts/fetch.manifest into the
# cache directory, which is not committed.
#
#   scripts/fetch.sh            fetch everything missing or out of date
#   scripts/fetch.sh z386 ...   only these entries
#   scripts/fetch.sh --check    report status, download nothing
#
# PC_CACHE overrides the cache location (default: <repo>/cache), e.g. to share
# one cache between several checkouts.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
manifest="$root/scripts/fetch.manifest"
cache=${PC_CACHE:-$root/cache}

check=0
if [ "${1:-}" = "--check" ]; then
	check=1
	shift
fi

only=" $* "

# True if entry $1 was asked for (or no names were given)
wanted() {
	[ "$only" = "  " ] || case $only in *" $1 "*) ;; *) return 1 ;; esac
}

# Clones $url at $rev into $dst; a no-op if it is already there
fetch_git() {
	name=$1 url=$2 rev=$3 dst=$cache/$1
	have=$(git -C "$dst" rev-parse -q --verify HEAD 2>/dev/null || true)
	if [ "$have" = "$rev" ]; then
		echo "$name: ok ($rev)"
		return 0
	fi
	if [ $check -eq 1 ]; then
		echo "$name: ${have:+out of date ($have), }needs fetch of $rev"
		status=1
		return 0
	fi
	echo "$name: fetching $url @ $rev"
	[ -d "$dst/.git" ] || { rm -rf "$dst"; git init -q "$dst"; }
	git -C "$dst" fetch -q --depth 1 "$url" "$rev"
	git -C "$dst" -c advice.detachedHead=false checkout -q --force FETCH_HEAD
	git -C "$dst" clean -qfdx
	git -C "$dst" submodule -q update --init --depth 1 --recursive
}

# Downloads $url to $dst and checks its sha256
fetch_file() {
	name=$1 url=$2 sum=$3 dst=$cache/$1
	if [ -f "$dst" ] && echo "$sum  $dst" | sha256sum -c --status 2>/dev/null; then
		echo "$name: ok"
		return 0
	fi
	if [ $check -eq 1 ]; then
		echo "$name: ${dst##*/} missing or wrong checksum"
		status=1
		return 0
	fi
	echo "$name: downloading $url"
	mkdir -p "$(dirname "$dst")"
	curl -fsSL -o "$dst.part" "$url"
	if ! echo "$sum  $dst.part" | sha256sum -c --status 2>/dev/null; then
		echo "$name: checksum mismatch, got $(sha256sum "$dst.part" | cut -d' ' -f1)" >&2
		rm -f "$dst.part"
		exit 1
	fi
	mv "$dst.part" "$dst"
}

for n; do
	grep -q "^$n[[:space:]]" "$manifest" || { echo "$n: not in $manifest" >&2; exit 1; }
done

mkdir -p "$cache"
status=0
grep -v '^[[:space:]]*\(#\|$\)' "$manifest" | {
	while read -r name kind url ref; do
		wanted "$name" || continue
		case $kind in
		git)  fetch_git "$name" "$url" "$ref" ;;
		file) fetch_file "$name" "$url" "$ref" ;;
		*)    echo "$manifest: $name: unknown kind '$kind'" >&2; exit 1 ;;
		esac
	done
	exit $status
}
