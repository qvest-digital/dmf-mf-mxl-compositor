#!/bin/sh
# Installs the licence texts of what libnvnmos.so is built from, one
# directory per component under OUT: NvNmos from its checkout, and every
# host package of the conan graph from the licenses/ folder of its conan
# package.
#
# avahi is LGPL-2.1-only and linked statically, so its directory also
# carries the source it was built from with the conan recipe and patches,
# and SOURCE.txt naming where that and the rest of libnvnmos.so come from,
# so the library can be relinked against a modified avahi.
#
#   licenses.sh OUT GRAPH NVNMOS_CHECKOUT
set -eu

out=$1 graph=$2 nvnmos=$3

mkdir -p "$out/nvnmos"
cp "$nvnmos/LICENSE" "$out/nvnmos/"

jq -r '[.graph.nodes[] | select(.context == "host" and .recipe != "Consumer")]
	| unique_by(.ref)[] | "\(.name) \(.package_folder)"' "$graph" |
	while read -r name dir; do
		mkdir -p "$out/$name"
		cp -R "$dir/licenses/." "$out/$name/"
	done

# Prints "VERSION RREV" of host package $1.
ref() {
	jq -r --arg n "$1" '.graph.nodes[] | select(.context == "host" and .name == $n)
		| "\(.version) \(.rrev)"' "$graph"
}

# Prints the source URL of version $2 in the conandata.yml of recipe $1.
srcurl() {
	url=$(awk -v v="$2" -v q="'" '
		/^[^ ]/ { s = ($0 == "sources:") }
		s && /^  [^ ]/ { k = $1; gsub(q, "", k); gsub(/"/, "", k); sub(/:$/, "", k) }
		s && k == v && $1 == "url:" { u = $2; gsub(q, "", u); gsub(/"/, "", u); print u }
	' "$(conan cache path "$1")/conandata.yml")
	[ -n "$url" ] || { echo "no source url for $1" >&2; exit 1; }
	echo "$url"
}

set -- $(ref avahi)
avahi_v=$1 avahi_ref="avahi/$1#$2"
set -- $(ref nmos-cpp)
nmos_v=$1 nmos_ref="nmos-cpp/$1#$2"
# Assigned before the here-document, where a failing substitution would
# leave a blank instead of stopping the build.
avahi_url=$(srcurl "$avahi_ref" "$avahi_v")
nmos_url=$(srcurl "$nmos_ref" "$nmos_v")
nvnmos_url=$(git -C "$nvnmos" remote get-url origin)
nvnmos_sha=$(git -C "$nvnmos" rev-parse HEAD)

src=$(conan cache path "$avahi_ref" --folder source)
tar -czf "$out/avahi/avahi-$avahi_v-source.tar.gz" \
	--owner=0 --group=0 --numeric-owner \
	--transform "s,^src,avahi-$avahi_v,;s,^conan[a-z]*\.[a-z]*$,conan/&,;s,^patches,conan/patches," \
	-C "$src" src patches \
	-C "$(conan cache path "$avahi_ref")" conanfile.py conandata.yml

cat >"$out/avahi/SOURCE.txt" <<EOF
avahi $avahi_v, LGPL-2.1-only, is linked statically into libnvnmos.so.

It is built by the ConanCenter recipe $avahi_ref
from $avahi_url
with the patches that recipe applies. avahi-$avahi_v-source.tar.gz in this
directory carries that source unmodified under avahi-$avahi_v/, and the
recipe with its patches under conan/.

libnvnmos.so is built from
  NvNmos $nvnmos_url
    at commit $nvnmos_sha,
    with the patches recorded in share/sbom/nvnmos.cdx.json
  nmos-cpp, ConanCenter recipe $nmos_ref,
    from $nmos_url
and the conan packages listed in share/sbom/nvnmos.cdx.json.
EOF
