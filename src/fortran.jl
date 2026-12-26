# Copyright (c) 2026 Antonio Saragga
# SPDX-License-Identifier: MIT

# Fortran, with LFortran: installed from conda-forge with MicroMamba.

const LFORTRAN_VERSION = "0.71.0"

fortran_folder() = joinpath(languages_folder(), "lfortran")
lfortran() = Sys.iswindows() ? joinpath(fortran_folder(), "Library", "bin", "lfortran.exe") : joinpath(fortran_folder(), "bin", "lfortran")

function installed_lfortran()
	isfile(lfortran()) || error("LFortran is not installed: install it first, with install_fortran().")
	return lfortran()
end

"""
    install_fortran()

Downloads LFortran, the compiler of Fortran, from conda-forge into `~/.pollis/lfortran`, about 250 MB; nothing outside
that folder changes. Does nothing when it is there already.
"""
function install_fortran()
	if !isfile(lfortran())
		println("Downloading LFortran...")
		mktempdir() do downloads  # what the installer keeps, and what it writes in the home folder, are deleted
			options = `--yes --quiet --no-rc --override-channels --channel conda-forge`
			install = `$(MicroMamba.executable()) create $options --root-prefix $downloads --prefix $(fortran_folder()) lfortran=$LFORTRAN_VERSION`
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

"""
    fortran(file; threads = 4)

Compiles the program `file` and runs it, in the folder it is in. What it prints goes to the screen, and so does what
LFortran says of a program it cannot compile. Loops marked for OpenMP run on `threads` threads. The compiled program goes
in a folder of its own, deleted afterwards.
"""
function fortran(file; threads = 4)
	mktempdir() do built
		program = joinpath(built, Sys.iswindows() ? "program.exe" : "program")
		compile = Cmd(fortran_command(file, "--openmp", "-o", program); dir = built)
		if success(pipeline(compile; stdout, stderr))
			run(ignorestatus(addenv(Cmd(`$program`; dir = dirname(abspath(file))), "OMP_NUM_THREADS" => threads)))
		end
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
