# Copyright (c) 2026 Antonio Saragga
# SPDX-License-Identifier: MIT

# Fortress, built from its source code with a Java of its own.

fortress_folder() = joinpath(languages_folder(), "fortress")  # Java, Ant and Fortress, all in this folder
java_folder() = joinpath(fortress_folder(), "java")
ant_folder() = joinpath(fortress_folder(), "ant")
fortress_home() = joinpath(fortress_folder(), "source")
java_home() = Sys.isapple() ? joinpath(java_folder(), "Contents", "Home") : java_folder()
java() = joinpath(java_home(), "bin", Sys.iswindows() ? "java.exe" : "java")
fortress_built() = joinpath(fortress_folder(), "built.txt")  # there once Fortress is built

class_path(files) = join(files, Sys.iswindows() ? ";" : ":")

"""
    install_fortress()

Downloads Java 11, from Eclipse Temurin, Apache Ant and the source code of Fortress, then builds Fortress, all in
`~/.pollis/fortress`, about 500 MB; nothing outside that folder changes, and a Java already on the computer is not used.
What is there already is not downloaded or built again.
"""
function install_fortress()
	install_java()
	install_ant()
	install_fortress_source()
	build_fortress()
	println("Fortress is ready, in $(fortress_folder())")
	return nothing
end

"""
    uninstall_fortress()

Deletes the folder of Fortress, with its Java. Your programs stay.
"""
function uninstall_fortress()
	rm(fortress_folder(); force = true, recursive = true)
	println("Fortress is uninstalled")
	return nothing
end

"""Downloads an archive that holds one folder, and puts that folder at `folder`; an error when the archive is not that of `checksum`."""
function download_folder(url, folder; checksum = nothing)
	unpacked = folder * "_unpacked"  # moved to its place once whole, so that a download cut short is made again
	rm(unpacked; force = true, recursive = true)
	mkpath(unpacked)
	archive = joinpath(unpacked, Sys.iswindows() ? "archive.zip" : "archive.tar.gz")
	Downloads.download(url, archive)
	if checksum !== nothing && bytes2hex(open(sha256, archive)) != checksum
		error("The file downloaded from $url is not the one published. Install Fortress again.")
	end
	if Sys.iswindows()
		run(pipeline(`$(p7zip()) x -y $archive -o$unpacked`; stdout = devnull))
	else
		run(`tar -xzf $archive -C $unpacked`)
	end
	rm(archive)
	mv(only(readdir(unpacked; join = true)), folder)
	rm(unpacked; recursive = true)
	return folder
end

"""Java 11, the last release for this computer, with the checksum its publisher gives."""
function install_java()
	isdir(java_folder()) && return nothing
	println("Downloading Java 11...")
	system = Sys.isapple() ? "mac" : Sys.iswindows() ? "windows" : "linux"
	processor = Sys.ARCH === :aarch64 ? "aarch64" : "x64"
	releases = "https://api.adoptium.net/v3/assets/latest/11/hotspot?os=$system&architecture=$processor&image_type=jdk"
	release = String(take!(Downloads.download(releases, IOBuffer())))
	package = match(r"\"package\":\s*\{(?<fields>[^}]*)\}", release)[:fields]
	link = String(match(r"\"link\":\s*\"(?<value>[^\"]+)\"", package)[:value])
	checksum = match(r"\"checksum\":\s*\"(?<value>[^\"]+)\"", package)[:value]
	return download_folder(link, java_folder(); checksum)
end

"""Ant, which builds Fortress."""
function install_ant()
	for name in ("ant", "ant-launcher")
		file = joinpath(mkpath(joinpath(ant_folder(), "lib")), "$name.jar")
		isfile(file) || Downloads.download("https://repo1.maven.org/maven2/org/apache/ant/$name/1.10.18/$name-1.10.18.jar", file)
	end
end

"""The source code of Fortress, in the version made to build with Java 9 and later."""
function install_fortress_source()
	isdir(fortress_home()) && return nothing
	println("Downloading Fortress...")
	commit = "eab48aa6d08f4349985db5935f37eb73f4b8f94c"
	archive_type = Sys.iswindows() ? "zip" : "tar.gz"
	return download_folder("https://github.com/pluckyporcupine/fortress/archive/$commit.$archive_type", fortress_home())
end

"""Builds Fortress, once; what the build says is in build.log."""
function build_fortress()
	isfile(fortress_built()) && return nothing
	println("Building Fortress...")
	log_file = joinpath(fortress_folder(), "build.log")
	ant_classes = class_path(joinpath.(ant_folder(), "lib", ["ant.jar", "ant-launcher.jar"]))
	build_file = joinpath(fortress_home(), "build.xml")
	build = `$(java()) -Dant.home=$(ant_folder()) -cp $ant_classes org.apache.tools.ant.launch.Launcher -noclasspath -f $build_file compile`
	build = addenv(build, "JAVA_HOME" => java_home(), "FORTRESS_HOME" => fortress_home(), "JAVA_TOOL_OPTIONS" => "-Dfile.encoding=UTF-8")
	if !success(pipeline(build; stdout = log_file, stderr = log_file))
		error("Fortress was not built. The end of $log_file says:\n", join(last(readlines(log_file), 25), '\n'))
	end
	run(interpreter_command(joinpath(fortress_home(), "ProjectFortress", "hello.fss"), 4))  # the first program is slower: it reads the library
	write(fortress_built(), "Fortress, built with Java 11")
	return nothing
end

function interpreter_command(file, threads)
	libraries = joinpath(fortress_home(), "ProjectFortress", "third_party")
	archives = ["junit/junit.jar", "asm/asm-all-3.1.jar", "xtc/xtc.jar", "jsr166y/jsr166y.jar", "plt/plt.jar", "unsigned/unsigned.jar", "astgen/astgen.jar", "scala/scala-compiler-2.10.7.jar", "scala/scala-library-2.10.7.jar"]
	classes = class_path([joinpath(fortress_home(), "ProjectFortress", "build"); joinpath.(libraries, archives)])
	command = `$(java()) -Xmx768m -Xss32m -Dfile.encoding=UTF-8 -cp $classes com.sun.fortress.Shell walk $file`
	return ignorestatus(addenv(command, "FORTRESS_HOME" => fortress_home(), "FORTRESS_THREADS" => threads))
end

"""
    fortress_command(file; threads = 4)

The command that runs the program `file` with the interpreter of Fortress, on `threads` threads.
"""
function fortress_command(file; threads = 4)
	isfile(fortress_built()) || error("Fortress is not installed: install it first, with install_fortress().")
	return interpreter_command(file, threads)
end

"""
    fortress(file; threads = 4)

Runs the program `file` with the interpreter of Fortress. What it prints goes to the screen. Loops, tuples and the
arguments of a function run in parallel, on `threads` threads.
"""
function fortress(file; threads = 4)
	run(fortress_command(file; threads))
	return nothing
end
