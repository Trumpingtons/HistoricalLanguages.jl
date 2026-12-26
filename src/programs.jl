# Copyright (c) 2026 Antonio Saragga
# SPDX-License-Identifier: MIT

# The programs that come with the package, and those that come with Fortress.

"""The folder that holds a folder for each language: `~/.pollis`, or the one named by the variable HISTORICAL_LANGUAGES_FOLDER."""
languages_folder() = get(ENV, "HISTORICAL_LANGUAGES_FOLDER", joinpath(homedir(), ".pollis"))

const PROGRAMS = joinpath(dirname(@__DIR__), "programs")
const FORTRAN_PROGRAMS = ["hello.f90", "largest.f", "squares.f90", "buffon.f90", "parallel.f90", "conjugate.f90"]
const FORTRESS_PROGRAMS = ["hello.fss", "buffons.fss", "sudoku.fss", "tictactoe.fss", "conjGrad.fss", "preconditioned.fss"]

"""
    program_names()

The names of the programs that [`copy_program`](@ref) copies: those of Fortran end in `.f90`, in free form, or `.f`, in
the fixed form of punched cards, and those of Fortress in `.fss`.
"""
program_names() = [FORTRAN_PROGRAMS; FORTRESS_PROGRAMS]

"""
    copy_program(name, folder)

Copies the program `name`, one of [`program_names`](@ref), to `folder`, and gives the file. A program already there is
kept, with the changes made to it. All programs of Fortress but `preconditioned.fss` come with Fortress itself, so
[`install_fortress`](@ref) goes first.

```julia
copy_program("buffon.f90", "~/programs/fortran")
```
"""
function copy_program(name, folder)
	name in program_names() || error("There is no program $name. The programs are $(join(program_names(), ", ", " and ")).")
	file = joinpath(mkpath(abspath(expanduser(folder))), name)
	isfile(file) || write(file, read(original_program(name)))
	return file
end

function original_program(name)
	name in FORTRAN_PROGRAMS && return joinpath(PROGRAMS, "fortran", name)
	name == "preconditioned.fss" && return joinpath(PROGRAMS, "fortress", name)
	demo = name == "hello.fss" ? [name] : ["demos", name]
	file = joinpath(fortress_home(), "ProjectFortress", demo...)
	isfile(file) || error("$name comes with Fortress: install it first, with install_fortress().")
	return file
end

"""
    own_program(file)

The full path of a program of your own; an error when there is no such file.
"""
function own_program(file)
	path = abspath(expanduser(file))
	isfile(path) || error(isempty(file) ? "Choose a file first." : "There is no file $path.")
	return path
end
