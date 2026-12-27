#!/bin/sh
# Convert a UE3 .ccmap and compile it with the CSSO Source toolchain.
#
#   tools/build_map.sh <map.ccmap> <csso root> [workdir]
#
# Environment:
#   MAPCONV  path to mapconv (default: ./mapconv)
#   CONTENT  CookedPC directory used to resolve referenced meshes/materials
#   MODELS   studiomdl (default) or mapconv: which compiler turns the extracted
#            QC/SMD into .mdl/.vvd/.vtx/.phy. mapconv writes them itself
#            (docs/formats/source-model.md) in a fraction of a second per
#            model, where studiomdl can wait minutes on a collision hull; it is
#            not the default until its models have been tried in game.
#
# The CSSO install keeps a working vbsp/vvis/vrad under bin/x64; the win32
# builds report a false leak even for a hand-written cube, so never use them.
set -eu

MAP=${1:?usage: build_map.sh <map.ccmap> <csso root> [workdir]}
CSSO=${2:?usage: build_map.sh <map.ccmap> <csso root> [workdir]}
WORK=${3:-$(mktemp -d)}
# OUTNAME names the compiled map in CSSO (default: the CrimeCraft name). The cross test
# uses a prefix so a converted map never overwrites one of CSSO's own.
STEM=$(basename "$MAP" .ccmap)
NAME=${OUTNAME:-$STEM}
# The tools are Windows binaries but the shell is POSIX: keep Windows paths for
# the .exe calls and convert to the shell's own drive paths for mkdir and cp:
# /mnt/c/... under WSL, /c/... under Git Bash (MSYS). Git Bash runs the .exe
# natively; WSL's interop dropped out mid-run once (2026-11-22: cp could not
# see a VMF mapconv had just written, then vbsp.exe ran as a shell script).
if [ -d /mnt/c ]; then DRIVE_ROOT=/mnt/; else DRIVE_ROOT=/; fi
win_to_wsl() {
	case "$1" in
	[A-Za-z]:*) printf '%s%s%s\n' "$DRIVE_ROOT" "$(printf %s "$1" | cut -c1 | tr A-Z a-z)" "$(printf %s "$1" | cut -c3-)" ;;
	*) printf '%s\n' "$1" ;;
	esac
}
WORK_WSL=$(win_to_wsl "$WORK")
CSSO_WSL=$(win_to_wsl "$CSSO")
CONTENT_WSL=$(win_to_wsl "${CONTENT:-}")
mkdir -p "$WORK_WSL"
MAPCONV=${MAPCONV:-./mapconv}

"$MAPCONV" convert --input "$MAP" --output "$WORK/$NAME.vmf"

# Deterministic spectator camera for captures: a spawn entity at CAPTURE_POS.
# The converter itself never emits spawns; this is a test-only aid.
if [ -n "${CAPTURE_POS:-}" ]; then
	for cls in info_player_terrorist info_player_counterterrorist info_player_start; do
		cat >> "$WORK_WSL/$NAME.vmf" <<EOF
entity
{
	"classname" "$cls"
	"origin" "$CAPTURE_POS"
	"angles" "0 0 0"
}
EOF
	done
fi

if [ -n "${CONTENT:-}" ]; then
	"$MAPCONV" extract --input "$MAP" --content "$CONTENT" --output "$WORK/assets"
	mkdir -p "$CSSO_WSL/csso/materials"
	cp -r "$WORK_WSL"/assets/materials/* "$CSSO_WSL/csso/materials/" 2>/dev/null || true
	cp "$WORK_WSL"/assets/*.vtf "$CSSO_WSL/csso/materials/" 2>/dev/null || true
	# Glob on the POSIX side, hand studiomdl the Windows spelling of the same file.
	for qc in "$WORK_WSL"/assets/"$STEM"/*.qc; do
		[ -f "$qc" ] || continue
		case "$qc" in *_nocollision.qc) continue ;; esac
		# Drop the previous build of this model first. A studiomdl that hangs
		# writes nothing, and the old files would pass for this build: 34 of
		# compound04's models stayed at the old scale that way (2026-11-22),
		# with the old .phy, since the retry below looks for a missing .mdl.
		mdl=$(sed -n 's/^\$modelname "\(.*\)"/\1/p' "$qc")
		if [ -n "$mdl" ]; then
			old="$CSSO_WSL/csso/models/${mdl%.mdl}"
			rm -f "$old.mdl" "$old.vvd" "$old.phy" "$old.dx90.vtx" "$old.dx80.vtx" "$old.sw.vtx"
		fi
		if [ "${MODELS:-studiomdl}" = mapconv ]; then
			"$MAPCONV" model --quiet --input "$WORK/assets/$STEM/$(basename "$qc")" --output "$CSSO/csso/models" ||
				echo "warning: $(basename "$qc"): mapconv model failed"
			continue
		fi
		# A model studiomdl cannot finish must not stall the whole map.
		timeout 120 "$CSSO_WSL/win32/studiomdl.exe" -game "$CSSO/csso" -nop4 "$WORK/assets/$STEM/$(basename "$qc")" >/dev/null 2>&1 || true
		# studiomdl can hang building convex hulls even for a hundred pieces
		# (arena01's road_light_Holder_01 at scale 1.5x1.5x2.25). A model with no
		# collision beats a prop that is missing from the map.
		if [ -n "$mdl" ] && [ ! -f "$CSSO_WSL/csso/models/$mdl" ] && grep -q '^\$collisionmodel' "$qc"; then
			bare="${qc%.qc}_nocollision.qc"
			sed '/^\$collisionmodel/,/^}/d' "$qc" > "$bare"
			timeout 120 "$CSSO_WSL/win32/studiomdl.exe" -game "$CSSO/csso" -nop4 "$WORK/assets/$STEM/$(basename "$bare")" >/dev/null 2>&1 || true
			echo "warning: $(basename "$qc"): collision did not compile; the model has none"
		fi
	done
fi

mkdir -p "$CSSO_WSL/csso/maps"
cp "$WORK_WSL/$NAME.vmf" "$CSSO_WSL/csso/maps/$NAME.vmf"
cd "$CSSO_WSL/csso/maps"

# -game must be relative here: the x64 tools fail to resolve the game root
# from an absolute path with spaces.
"$CSSO_WSL/bin/x64/vbsp.exe" -game .. "$NAME.vmf"
"$CSSO_WSL/bin/x64/vvis.exe" -fast -game .. "$NAME.bsp"
# -StaticPropLighting bakes light per model vertex. Without it a model is lit
# from its origin alone, and UE3 meshes placed at the world origin (arena01's
# floor) sample a solid leaf and render black.
"$CSSO_WSL/bin/x64/vrad.exe" -fast -StaticPropLighting -game .. "$NAME.bsp"

echo "built $CSSO/csso/maps/$NAME.bsp"
