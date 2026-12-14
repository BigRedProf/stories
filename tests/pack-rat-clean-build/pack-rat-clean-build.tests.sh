#!/usr/bin/env bash
# Regression test for issue #20: a Compile glob evaluated before prc ran used
# to ship an assembly with no [AssemblyRegistrationHelper] class on the first
# build of a clean tree. This deletes obj/ and bin/ for each Data project,
# builds it exactly once, and checks the generated pack rats landed in the
# assembly. Not part of `task verify`: it mutates build output on purpose,
# which the fast inner loop otherwise avoids. Run it with `task test:packrat`.
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
configuration="${BRP_DOTNET_CONFIGURATION:-Debug}"

projects=(
	"src/Core.Data/BigRedProf.Stories.Core.Data.csproj:BigRedProf.Stories.Core.Data"
	"src/Logging.Data/BigRedProf.Stories.Logging.Data.csproj:BigRedProf.Stories.Logging.Data"
	"src/StoriesCli.Data/BigRedProf.Stories.StoriesCli.Data.csproj:BigRedProf.Stories.StoriesCli.Data"
)

passed=0
failed=0

for entry in "${projects[@]}"; do
	csproj="${entry%%:*}"
	assemblyName="${entry##*:}"
	projectDir="${root}/$(dirname "$csproj")"
	log="$(mktemp)"

	rm -rf "${projectDir}/obj" "${projectDir}/bin"

	if ! dotnet build "${root}/${csproj}" -c "$configuration" --nologo >"$log" 2>&1; then
		echo "FAIL  ${csproj} did not build cleanly"
		cat "$log"
		failed=$((failed + 1))
		rm -f "$log"
		continue
	fi
	rm -f "$log"

	dll="$(find "${projectDir}/bin" -name "${assemblyName}.dll" | head -1)"
	if [ -z "$dll" ]; then
		echo "FAIL  ${csproj} produced no ${assemblyName}.dll under ${projectDir}/bin"
		failed=$((failed + 1))
		continue
	fi

	if ! grep -q "AssemblyRegistrationHelper" "$dll"; then
		echo "FAIL  ${dll} has no [AssemblyRegistrationHelper] class after one clean build"
		failed=$((failed + 1))
		continue
	fi

	echo "PASS  ${csproj} compiles its pack rats in one clean build"
	passed=$((passed + 1))
done

echo
echo "[pack-rat-clean-build] ${passed} passed, ${failed} failed."
[ "$failed" -eq 0 ]
