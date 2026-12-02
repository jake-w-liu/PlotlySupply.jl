using Documenter: HTMLWriter

function stage_pages(root)
	versions = readdir(root)
	"dev" in versions || error("The site is missing the development build")
	for version in versions
		page = joinpath(root, version)
		isfile(joinpath(page, "index.html")) || error("Missing documentation build for $version")
		HTMLWriter.generate_siteinfo_file(page, version, version == "dev")
	end

	entries, aliases = HTMLWriter.expand_versions(root, ["stable" => "v^", "v#.#", "dev" => "dev"])
	first(entries) == "stable" || error("The site is missing the stable release build")
	HTMLWriter.generate_version_file(joinpath(root, "versions.js"), entries, aliases)
	HTMLWriter.generate_redirect_file(joinpath(root, "index.html"), entries)
	for (alias, version) in aliases
		cp(joinpath(root, version), joinpath(root, alias))
	end
	for (dir, folders, files) in walkdir(root)
		any(name -> islink(joinpath(dir, name)), folders) && error("Symlinked folder in $dir")
		any(name -> islink(joinpath(dir, name)), files) && error("Symlinked file in $dir")
	end
	return nothing
end

stage_pages(only(ARGS))
