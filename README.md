# HistoricalLanguages.jl

Programs in Fortran and in Fortress, run from Julia.

- **Fortran**, with [LFortran](https://lfortran.org), from the punched cards of 1956 to modules and parallel loops: a program compiled and run, each stage of its compilation, and a prompt that runs statements as they are typed.
- **Fortran to Julia**: `translate_fortran` writes a program again in Julia, with its modules, whole-array expressions, `FORMAT` layouts and OpenMP loops. What it does not translate it names, with its line.
- **Fortress**, the language Sun Microsystems designed to take the place of Fortran, built from its source code and run by its interpreter.
- **Comparisons**: the same calculation timed in each language and in Julia.

Each language is installed in a folder of its own, `~/.pollis/lfortran` or `~/.pollis/fortress`, or under the folder named by the variable `HISTORICAL_LANGUAGES_FOLDER`, and `uninstall_fortran` and `uninstall_fortress` remove it. On Windows, Fortran also needs Microsoft's linker, from the free Build Tools for Visual Studio, with Desktop development with C++.

```julia
using HistoricalLanguages

install_fortran()
program = copy_program("largest.f", "programs")   # the first example of the Fortran manual of 1956
fortran(program)
print(translate_fortran(program))            # the same program in Julia

install_fortress()
fortress(copy_program("buffons.fss", "programs"); threads = 4)
```

`program_names()` lists the programs it comes with. Those in Fortress are Sun's, under the licence in `programs/fortress/LICENSE`.

## Installation

```julia
using Pkg
Pkg.Registry.add(url = "https://github.com/Trumpingtons/PollisRegistry")
Pkg.add("HistoricalLanguages")
```

MIT licence.
