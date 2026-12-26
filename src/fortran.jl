# Copyright (c) 2026 Antonio Saragga
# SPDX-License-Identifier: MIT

# Fortran, with LFortran: installed from conda-forge with MicroMamba.

const LFORTRAN_VERSION = "0.71.0"

fortran_folder() = joinpath(languages_folder(), "lfortran")
lfortran() = Sys.iswindows() ? joinpath(fortran_folder(), "Library", "bin", "lfortran.exe") : joinpath(fortran_folder(), "bin", "lfortran")

"""The library of OpenMP, which runs parallel loops: LFortran's own package does not bring it."""
openmp_library() = joinpath(fortran_folder(), Sys.iswindows() ? joinpath("Library", "lib", "libomp.lib") : joinpath("lib", Sys.isapple() ? "libomp.dylib" : "libomp.so"))

function installed_lfortran()
	isfile(lfortran()) || error("LFortran is not installed: install it first, with install_fortran().")
	return lfortran()
end

"""
    install_fortran()

Downloads LFortran, the compiler of Fortran, and the library of OpenMP from conda-forge into `~/.pollis/lfortran`, about
250 MB; nothing outside that folder changes. Does nothing when they are there already. On Windows a program is linked by
Microsoft's linker, which comes with Visual Studio or its Build Tools and is not installed here.
"""
function install_fortran()
	if !isfile(lfortran()) || !isfile(openmp_library())
		println("Downloading LFortran...")
		mktempdir() do downloads  # what the installer keeps, and what it writes in the home folder, are deleted
			options = `--yes --quiet --no-rc --override-channels --channel conda-forge`
			action = isfile(lfortran()) ? "install" : "create"
			install = `$(MicroMamba.executable()) $action $options --root-prefix $downloads --prefix $(fortran_folder()) lfortran=$LFORTRAN_VERSION llvm-openmp`
			run(addenv(install, "HOME" => downloads, "USERPROFILE" => downloads))
		end
	end
	println("LFortran is ready, in $(fortran_folder())")
	return nothing
end

"""
    uninstall_fortran()

Deletes the folder of LFortran. Your programs stay.
"""
function uninstall_fortran()
	rm(fortran_folder(); force = true, recursive = true)
	println("LFortran is uninstalled")
	return nothing
end

"""
    fortran_command(file, options...)

The command that starts LFortran on `file` with the options given. A file that ends in `.f`, `.for`, `.ftn` or `.f77` is
read in fixed form, the layout of punched cards, with what later standards of Fortran removed.

```julia
run(fortran_command("squares.f90", "--show-llvm"))
```
"""
function fortran_command(file, options...)
	fixed_form = lowercase(splitext(file)[2]) in (".f", ".for", ".ftn", ".f77")
	form = fixed_form ? ["--fixed-form", "--std=legacy"] : String[]
	return `$(installed_lfortran()) $form $(collect(String, options)) $(abspath(file))`
end

"""The variables that lead Windows to Microsoft's linker and its libraries, once they are found."""
const LINKER = Dict{String, String}()

"""Compiles `file`, with the options given, to a program in `folder`; gives the program, or nothing when it cannot be compiled."""
function compile_fortran(file, folder, options...)
	program = joinpath(folder, Sys.iswindows() ? "program.exe" : "program")
	made = Sys.iswindows() ? joinpath(folder, "program.obj") : program
	compile = fortran_command(file, options..., (Sys.iswindows() ? ["-c"] : String[])..., "-o", made)
	success(pipeline(Cmd(compile; dir = folder); stdout, stderr)) || return nothing
	return Sys.iswindows() && !link_on_windows(made, program) ? nothing : program
end

"""Links what LFortran compiled, with the functions of OpenMP that Windows lacks. What the linker says is shown only when it fails."""
function link_on_windows(compiled, program)
	isempty(LINKER) && merge!(LINKER, microsoft_linker())
	libraries, missing_functions = dirname(openmp_library()), joinpath(@__DIR__, "openmp_windows.c")
	runtime = joinpath(libraries, "lfortran_runtime_static.lib")
	link = `cl /nologo /O2 /Zl $missing_functions $compiled $runtime /Fe:$program /link /LIBPATH:$libraries libomp.lib`
	said = IOBuffer()
	linked = success(pipeline(addenv(Cmd(link; dir = dirname(program)), LINKER...); stdout = said, stderr = said))
	linked || print(String(take!(said)))
	return linked
end

"""The command that runs a compiled program, on `threads` threads; on Windows it finds the library of OpenMP by the path."""
function program_command(program; threads = 1)
	command = addenv(`$program`, "OMP_NUM_THREADS" => threads)
	return Sys.iswindows() ? addenv(command, "PATH" => joinpath(fortran_folder(), "Library", "bin") * ";" * ENV["PATH"]) : command
end

"""The variables that Visual Studio, or its Build Tools, sets for its linker."""
function microsoft_linker()
	finder = joinpath(get(ENV, "ProgramFiles(x86)", raw"C:\Program Files (x86)"), "Microsoft Visual Studio", "Installer", "vswhere.exe")
	tools = "Microsoft.VisualStudio.Component.VC.Tools.x86.x64"
	studio = isfile(finder) ? readchomp(`$finder -latest -products "*" -requires $tools -property installationPath`) : ""
	isempty(studio) && error("Fortran on Windows needs Microsoft's linker: install the Build Tools for Visual Studio, with Desktop development with C++, from https://visualstudio.microsoft.com/downloads/, then run this again.")
	return mktempdir() do folder
		script = joinpath(folder, "variables.bat")
		write(script, "@call \"", joinpath(studio, "VC", "Auxiliary", "Build", "vcvars64.bat"), "\" >nul\r\n@set\r\n")
		lines = split.(filter(contains('='), readlines(`cmd /c $script`)), '='; limit = 2)
		return Dict(uppercase(name) => String(value) for (name, value) in lines if !isempty(name))
	end
end

"""
    fortran(file; threads = 4)

Compiles the program `file` and runs it, in the folder it is in. What it prints goes to the screen, and so does what
LFortran says of a program it cannot compile. Loops marked for OpenMP run on `threads` threads. The compiled program goes
in a folder of its own, deleted afterwards.
"""
function fortran(file; threads = 4)
	mktempdir() do built
		program = compile_fortran(file, built, "--openmp")
		program === nothing || run(ignorestatus(Cmd(program_command(program; threads); dir = dirname(abspath(file)))))
	end
	return nothing
end

"""
    fortran_prompt()

Starts LFortran's prompt, where each line of Fortran runs as it is typed. Ctrl+D returns to Julia.
"""
function fortran_prompt()
	run(ignorestatus(`$(installed_lfortran())`))
	return nothing
end

"""The stages of a compilation, with the end of the name of the file each is written to."""
const STAGES = Dict("ast" => ".txt", "asr" => ".txt", "ast-f90" => ".f90", "llvm" => ".ll", "asm" => ".s", "wat" => ".wat", "c" => ".c", "julia" => ".jl")

"""
    translate_fortran(file)

The Fortran program `file` in Julia, as a text. LFortran reads the program, and this package writes the Julia from what
LFortran has found. Throws [`Untranslated`](@ref) at a statement that is not translated yet, with its line.

```julia
print(translate_fortran("squares.f90"))
```
"""
translate_fortran(file) = FortranToJulia.translate_fortran(file, (options...) -> fortran_command(file, options...))

"""
    fortran_stage(file, stage)

Writes what LFortran makes of the program `file` at a stage of the compilation, in the folder `stages` beside it, and
gives the file written. `stage` is `"ast"`, the syntax tree; `"asr"`, the tree with the meaning of each name;
`"ast-f90"`, the program in free form; `"llvm"`; `"asm"`, machine code; or a translation, `"c"`, `"wat"` (WebAssembly)
or `"julia"`, which is that of [`translate_fortran`](@ref). An error says why a stage cannot be made.
"""
function fortran_stage(file, stage)
	haskey(STAGES, stage) || error("There is no stage $stage. The stages are $(join(sort!(collect(keys(STAGES))), ", ", " and ")).")
	made = stage == "julia" ? translate_fortran(file) : stage_text(file, stage)
	name = first(splitext(basename(file))) * "_" * replace(stage, "-f90" => "_free_form") * STAGES[stage]
	stage_file = joinpath(mkpath(joinpath(dirname(abspath(file)), "stages")), name)
	write(stage_file, made)
	return stage_file
end

function stage_text(file, stage)
	made, messages = IOBuffer(), IOBuffer()
	mktempdir() do folder  # some stages leave files where LFortran runs
		command = Cmd(fortran_command(file, "--no-color", "--show-$stage"); dir = folder)
		success(pipeline(command; stdout = made, stderr = messages)) && return take!(made)
		reasons = filter(line -> occursin(r"error|Exception", line), split(String(take!(messages)), '\n'))
		error("LFortran cannot make this stage of $(basename(file)) yet. $(isempty(reasons) ? "" : last(reasons))")
	end
end

"""
    show_stage(file, stage; threads = 4)

Opens in the editor what LFortran makes of the program `file` at a stage of the compilation, one of those of
[`fortran_stage`](@ref). With `"julia"`, the translation is also run, in a Julia of its own with `threads` threads. When a
stage cannot be made, says why.
"""
function show_stage(file, stage; threads = 4)
	stage_file = try
		fortran_stage(file, stage)
	catch problem
		problem isa Union{Untranslated, ErrorException} || rethrow()
		println(problem isa Untranslated ? "$(basename(file)) is " : "", sprint(showerror, problem))
		return nothing
	end
	edit(stage_file)
	stage == "julia" && run(ignorestatus(translation_command(stage_file; threads)))
	return nothing
end

"""The command that runs a translation in a Julia of its own, which needs the standard library and no other package."""
translation_command(file; threads = 4) = addenv(`$(Base.julia_cmd()) --startup-file=no --threads=$threads $file`, "JULIA_LOAD_PATH" => "@stdlib", "JULIA_PROJECT" => nothing)
