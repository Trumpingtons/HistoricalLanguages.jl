# Copyright (c) 2026 Antonio Saragga
# SPDX-License-Identifier: MIT

# The same calculation in a historical language and in Julia, timed: each program is run twelve times, and the first two,
# slower as each language warms up, are left out.

const RUNS = 12
typical(times) = median(times[3:end])

# ---- Fortran ----

"""The steps that the points of an `n` by `n` grid over the Mandelbrot set take to escape, as programs/fortran/escape_time.f90 counts them."""
function escape(n)
	total = 0
	for j in 1:n
		cy = -1.5 + 3.0 * (j - 1) / (n - 1)
		for i in 1:n
			cx = -2.0 + 3.0 * (i - 1) / (n - 1)
			x = 0.0
			y = 0.0
			for k in 1:200
				t = x * x - y * y + cx
				y = 2 * x * y + cy
				x = t
				x * x + y * y > 4 && break
				total += 1
			end
		end
	end
	return total
end

"""The typical milliseconds of escape_time.f90, compiled with the options given, and the steps it counts."""
function fortran_escape(options...)
	mktempdir() do built
		file = joinpath(PROGRAMS, "fortran", "escape_time.f90")
		lines = split.(readlines(Cmd(with_linker(fortran_command(file, options...)); dir = built)))
		return typical(parse.(Float64, first.(lines))), parse(Int, last(last(lines)))
	end
end

"""
    compare_fortran()

Times the escape of 250,000 points of the Mandelbrot set in Fortran, compiled as [`fortran`](@ref) does and optimised, and
in Julia, all on one thread, and prints the median of ten runs of each, with the steps each counts. Gives the
milliseconds, as `(; fortran, optimised, julia)`.
"""
function compare_fortran()
	plain, plain_steps = fortran_escape()
	optimised, optimised_steps = fortran_escape("--fast", "--no-fast-math")  # with the arithmetic as written, as Julia's
	julia = typical([1000 * @elapsed(escape(500)) for run in 1:RUNS])
	println("Fortran, as it runs:    ", round(plain; digits = 1), " ms, ", plain_steps, " steps")
	println("Fortran, optimised:     ", round(optimised; digits = 1), " ms, ", optimised_steps, " steps")
	println("Julia:                  ", round(julia; digits = 1), " ms, ", escape(500), " steps")
	return (; fortran = plain, optimised, julia)
end

# ---- Fortress ----

"""An estimate of pi from `count` throws of Buffon's needle, line for line as programs/fortress/needle.fss."""
function buffon(count)
	needle = 20.0
	height = 200.0
	hits = 0.0
	n = 0.0
	for i in 1:count
		delta_x = 2.0 * rand() - 1.0
		delta_y = 2.0 * rand() - 1.0
		rsq = delta_x^2 + delta_y^2
		if 0.0 < rsq < 1.0
			y1 = height * rand()
			y2 = y1 + needle * (delta_y / sqrt(rsq))
			low = min(y1, y2)
			high = max(y1, y2)
			if ceil(low / needle) == floor(high / needle)
				hits += 1.0
			end
			n += 1.0
		end
	end
	return 2.0 / (hits / n)
end

"""
    ready_to_interpret(f, arguments...)

The call `f(arguments...)` ready to run in JuliaInterpreter.jl, the interpreter of Julia's debugger, as `(interpreter,
frame)`: `frame` holds the statements of `f`, its variables and the place reached, and `interpreter` carries out those
statements and calls compiled functions for the rest.

```julia
using JuliaInterpreter
interpreter, frame = ready_to_interpret(quarter_circle, 3)
JuliaInterpreter.finish_and_return!(interpreter, frame)
```
"""
ready_to_interpret(f, arguments...) = (JuliaInterpreter.NonRecursiveInterpreter(), JuliaInterpreter.enter_call(f, arguments...))

interpreted(f, arguments...) = JuliaInterpreter.finish_and_return!(ready_to_interpret(f, arguments...)...)

"""
    quarter_circle(count)

The share of `count` random points of a square that fall in a quarter of a circle: a short function, to follow in an
interpreter.
"""
function quarter_circle(count)
	hits = 0
	for i in 1:count
		if rand()^2 + rand()^2 < 1
			hits += 1
		end
	end
	return hits / count
end

"""
    compare_fortress()

Times 30,000 throws of Buffon's needle in the interpreter of Fortress, in JuliaInterpreter.jl, which interprets only the
lines of the program, and in Julia compiled, all on one thread, and prints the median of ten runs of each. Gives the
milliseconds, as `(; fortress, interpreted, compiled)`.
"""
function compare_fortress()
	throws = 30_000
	file = joinpath(PROGRAMS, "fortress", "needle.fss")
	fortress = typical(parse.(Float64, split(read(fortress_command(file; threads = 1), String))))
	interpreted_time = typical([1000 * @elapsed(interpreted(buffon, throws)) for run in 1:RUNS])
	compiled = typical([1000 * @elapsed(buffon(throws)) for run in 1:RUNS])
	println("Fortress, interpreted:  ", round(fortress; sigdigits = 3), " ms")
	println("Julia, interpreted:     ", round(interpreted_time; sigdigits = 3), " ms")
	println("Julia, compiled:        ", round(compiled; sigdigits = 3), " ms")
	return (; fortress, interpreted = interpreted_time, compiled)
end
