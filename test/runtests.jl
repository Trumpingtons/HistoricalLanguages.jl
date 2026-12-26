using HistoricalLanguages
using Test

const PROGRAMS = joinpath(@__DIR__, "programs")

"""What `run()` prints."""
function printed(run)
	path, io = mktemp()
	redirect_stdout(run, io)
	close(io)
	return read(path, String)
end

in_fortran(file) = printed(() -> fortran(file; threads = 2))
function in_julia(file)
	path = joinpath(mktempdir(), "translated.jl")
	write(path, translate_fortran(file))
	return read(HistoricalLanguages.translation_command(path; threads = 2), String)
end

# The two languages write a number without a format with other digits, and .true. as T: words are compared as values
value(word) = word in ("T", "F") ? word == "T" : something(tryparse(Bool, word), tryparse(Float64, word), Some(word))
same(first::Number, second::Number) = isapprox(first, second; rtol = 1e-6)
same(first, second) = first == second
same_text(first, second) = (a = value.(split(first)); b = value.(split(second)); length(a) == length(b) && all(same.(a, b)))
numbers(text) = [parse(Float64, found.match) for found in eachmatch(r"-?\d+\.\d+(E[-+]\d+)?", text)]

@testset "HistoricalLanguages" begin
	folder = mktempdir()

	@testset "Programs" begin
		file = copy_program("hello.f90", folder)
		write(file, "changed")
		@test read(copy_program("hello.f90", folder), String) == "changed"
		rm(file)
		@test_throws "no program" copy_program("goodbye.f90", folder)
		@test_throws "no file" own_program(joinpath(folder, "goodbye.f90"))
		@test_throws "Choose a file" own_program("")
	end

	@testset "Not installed" begin
		withenv("HISTORICAL_LANGUAGES_FOLDER" => mktempdir()) do
			@test_throws "install_fortran()" fortran(copy_program("hello.f90", folder))
			@test_throws "install_fortress()" fortress("hello.fss")
			@test_throws "install_fortress()" copy_program("sudoku.fss", folder)
			mkpath(joinpath(ENV["HISTORICAL_LANGUAGES_FOLDER"], "lfortran", "bin"))
			@test occursin("uninstalled", printed(uninstall_fortran))
			@test isempty(readdir(ENV["HISTORICAL_LANGUAGES_FOLDER"]))
		end
	end

	install_fortran()

	@testset "Fortran" begin
		largest = " THE LARGEST OF THESE   8 NUMBERS IS   17.25"
		for (name, text) in ("hello.f90" => "Hello, World!", "largest.f" => largest, "squares.f90" => "The sum of the first 10 squares is 385")
			file = copy_program(name, folder)
			@test strip(in_fortran(file)) == strip(text)
			@test strip(in_julia(file)) == strip(text)
		end
		for run in (in_fortran, in_julia)
			@test numbers(run(copy_program("buffon.f90", folder)))[1] ≈ pi atol = 0.02
			@test numbers(run(copy_program("parallel.f90", folder)))[1] ≈ pi atol = 1e-9
			errors = numbers(run(copy_program("conjugate.f90", folder)))
			@test !isempty(errors) && all(<(1e-7), errors)
		end
	end

	@testset "Translation of $name" for name in readdir(PROGRAMS)
		file = joinpath(PROGRAMS, name)
		@test same_text(in_fortran(file), in_julia(file))
	end

	@testset "What is not translated" begin
		reads, wrong = joinpath(folder, "reads.f90"), joinpath(folder, "wrong.f90")
		write(reads, "program r\ninteger :: n\nn = 1\nread *, n\nprint *, n\nend program r\n")
		write(wrong, "program r\ninteger :: n\nm = 1\nend program r\n")
		problem = try translate_fortran(reads) catch problem problem end
		@test (problem.what, problem.line) == ("the statement READ", 4)
		problem = try translate_fortran(wrong) catch problem problem end
		@test problem.line == 0 && occursin("'m' is not declared", problem.what)
		@test occursin("in line 4", printed(() -> show_stage(reads, "julia")))
	end

	@testset "Stages" begin
		file = copy_program("squares.f90", folder)
		for (stage, name, text) in (("ast", "squares_ast.txt", "squares"), ("asr", "squares_asr.txt", "squares"), ("ast-f90", "squares_ast_free_form.f90", "integer function squares"), ("llvm", "squares_llvm.ll", "define"), ("asm", "squares_asm.s", "main"), ("c", "squares_c.c", "int"), ("wat", "squares_wat.wat", "(module"), ("julia", "squares_julia.jl", "function squares(n)"))
			made = fortran_stage(file, stage)
			@test made == joinpath(folder, "stages", name)
			@test occursin(text, read(made, String))
		end
		@test_throws "no stage" fortran_stage(file, "cobol")
	end

	@testset "Comparison with Fortran" begin
		times = nothing
		text = printed(() -> times = compare_fortran())
		@test all(>(0), times)
		@test allequal(found[1] for found in eachmatch(r"(\d+) steps", text))
	end

	install_fortress()

	@testset "Fortress" begin
		@test occursin("Hello", printed(() -> fortress(copy_program("hello.fss", folder))))
		@test any(number -> isapprox(number, pi; atol = 0.5), numbers(printed(() -> fortress(copy_program("buffons.fss", folder); threads = 2))))
		@test all(>(0), (printed(() -> global times = compare_fortress()); times))
	end

	@testset "Interpreter" begin
		interpreter, frame = ready_to_interpret(quarter_circle, 10_000)
		@test HistoricalLanguages.JuliaInterpreter.finish_and_return!(interpreter, frame) ≈ pi / 4 atol = 0.05
	end
end
