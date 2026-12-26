# Copyright (c) 2026 Antonio Saragga
# SPDX-License-Identifier: MIT

"""
Programs in two languages of scientific computing, run from Julia: Fortran, with LFortran, and Fortress, the language of
Sun Microsystems. Each is installed in one folder, and leaves nothing else on the computer.

```julia
using HistoricalLanguages
install_fortran()
program = copy_program("largest.f", "programs")  # the first example of the Fortran manual of 1956
fortran(program)
show_stage(program, "julia")  # the program translated to Julia, then run
```
"""
module HistoricalLanguages

using Downloads: Downloads
using InteractiveUtils: edit
using JuliaInterpreter: JuliaInterpreter
using MicroMamba: MicroMamba
using SHA: sha256
using Statistics: median
using p7zip_jll: p7zip

export copy_program, own_program, program_names
export install_fortran, uninstall_fortran, fortran, fortran_command, fortran_prompt, fortran_stage, show_stage
export translate_fortran, Untranslated, compare_fortran
export install_fortress, uninstall_fortress, fortress, fortress_command, compare_fortress
export quarter_circle, ready_to_interpret

include("programs.jl")
include("fortran_to_julia.jl")
using .FortranToJulia: Untranslated
include("fortran.jl")
include("fortress.jl")
include("comparisons.jl")

end
