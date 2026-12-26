# Copyright (c) 2026 Antonio Saragga
# SPDX-License-Identifier: MIT

# Fortran to Julia, in two passes. LFortran makes the first: it reads the program and gives its abstract semantic
# representation, in which every name is found and every type known. This file is the second: it writes Julia from that
# representation. A statement it does not translate stops it, with the statement's line.
#
# The numbers of the functions (ELEMENTAL, ARRAY and SUBROUTINE below) are those of LFortran 0.71.0, the version that
# install_fortran installs: they, and the names of the fields, are to be checked before another version is used.
module FortranToJulia

export translate_fortran, Untranslated

# ---- The representation, read from `lfortran --show-asr --clojure` ----

"""A node of the representation: what it is, its fields, and its place in the order the nodes are written."""
struct Node
	kind::Symbol
	fields::Dict{Symbol, Any}
	id::Int
end
Base.getindex(node::Node, field::Symbol) = get(node.fields, field, nothing)

"""A name, in the table of names `table`."""
struct Name
	table::Int
	text::String
end

"""
    Untranslated

What stops [`translate_fortran`](@ref): `what`, a statement or function of Fortran that has no Julia yet, and `line`, its
line in the program. When LFortran does not accept the program at all, `what` is what LFortran says, and `line` is 0.
"""
struct Untranslated <: Exception
	what::String
	line::Union{Int, Nothing}
end
function Base.showerror(io::IO, stop::Untranslated)
	stop.line == 0 && return print(io, "not translated to Julia, as LFortran does not accept it:\n", stop.what)
	print(io, "not translated to Julia yet: ", stop.what, stop.line === nothing ? "." : ", in line $(stop.line).")
end

mutable struct Reader
	tokens::Vector{SubString{String}}
	at::Int
	nodes::Int
end

function next_token(reader)
	reader.at += 1
	return reader.tokens[reader.at-1]
end

"""Reads what comes next: a node, a name, a list, a table or a value."""
function read_form(reader)
	token = next_token(reader)
	if token == "("
		kind = Symbol(next_token(reader))
		if kind == :SymbolRef
			name = Name(read_form(reader), read_form(reader))
			next_token(reader)
			return name
		end
		id = reader.nodes += 1
		fields = Dict{Symbol, Any}()
		while reader.tokens[reader.at] != ")"
			field = read_form(reader)
			fields[field] = read_form(reader)
		end
		next_token(reader)
		return Node(kind, fields, id)
	elseif token == "["
		list = Any[]
		while reader.tokens[reader.at] != "]"
			push!(list, read_form(reader))
		end
		next_token(reader)
		return list
	elseif token == "{"
		table = Pair{String, Node}[]
		while reader.tokens[reader.at] != "}"
			name = read_form(reader)
			push!(table, name => read_form(reader))
		end
		next_token(reader)
		return table
	end
	token == "nil" && return nothing
	token == "true" && return true
	token == "false" && return false
	token == "#asr/bytes" && return hex2bytes(read_form(reader))
	startswith(token, '"') && return unescape_string(chop(token; head = 1, tail = 1))
	startswith(token, ':') && return Symbol(chop(token; head = 1, tail = 0))
	return something(tryparse(Int, token), String(token))  # a real number stays as it is written until its kind is known
end

function read_representation(text)
	tokens = [found.match for found in eachmatch(r"\"(?:[^\"\\]|\\.)*\"|[()\[\]{}]|[^\s()\[\]{}\"]+"s, text)]
	return read_form(Reader(tokens, 1, 0))
end

"""The line of node number `id`, from the same representation in JSON, which has the lines but rounds the numbers; nothing when it is not found."""
function line_of(json, id)
	count, depth = 0, 0
	for found in eachmatch(r"\"node\":\s*\"\w+\"|\"loc\":\s*\{[^{}]*?\"first_line\":\s*(?<line>\d+)[^{}]*\}|\"(?:[^\"\\]|\\.)*\"|[{}]"s, json)
		if count < id
			startswith(found.match, "\"node\"") && (count += 1)
		elseif found.match == "{"
			depth += 1
		elseif found.match == "}"
			depth -= 1
		elseif depth == 0 && found[:line] !== nothing
			return parse(Int, found[:line])
		end
	end
	return nothing
end

# ---- Formats ----

"""The text inside the brackets that open `text`, and what follows them; nothing when they do not close."""
function bracketed(text)
	depth, quoted = 0, nothing
	for (position, char) in pairs(text)
		if quoted !== nothing
			char == quoted && (quoted = nothing)
		elseif char in ('"', '\'')
			quoted = char
		elseif char == '('
			depth += 1
		elseif char == ')'
			depth -= 1
			depth == 0 && return SubString(text, 2, prevind(text, position)), SubString(text, nextind(text, position))
		end
	end
	return nothing
end

"""
The pieces of a format, each a text or, as `(:value, "%7.2f")`, the place of a value; nothing when a part of it has no
equal in @printf, as G, L, T and the E of Fortran, which starts its numbers with 0.
"""
function format_pieces(format)
	pieces = Any[]
	rest = lstrip(format, [' ', ','])
	while !isempty(rest)
		if (found = match(r"^(?<length>\d+)h"i, rest)) !== nothing
			rest = chopprefix(rest, found.match)
			text = first(rest, parse(Int, found[:length]))
			push!(pieces, text)
			rest = chopprefix(rest, text)
		elseif (found = match(r"^(?<quote>[\"'])(?<text>(?:(?!\k<quote>).|\k<quote>{2})*)\k<quote>"s, rest)) !== nothing
			push!(pieces, replace(found[:text], found[:quote]^2 => found[:quote]))
			rest = chopprefix(rest, found.match)
		elseif (found = match(r"^(?<count>\d*)\s*(?=\()", rest)) !== nothing
			group = bracketed(chopprefix(rest, found.match))
			group === nothing && return nothing
			inside = format_pieces(first(group))
			inside === nothing && return nothing
			foreach(_ -> append!(pieces, inside), 1:something(tryparse(Int, found[:count]), 1))
			rest = last(group)
		elseif (found = match(r"^(?<count>\d*)x"i, rest)) !== nothing
			push!(pieces, " "^something(tryparse(Int, found[:count]), 1))
			rest = chopprefix(rest, found.match)
		elseif (found = match(r"^(?<count>\d*)/"i, rest)) !== nothing
			push!(pieces, "\n"^something(tryparse(Int, found[:count]), 1))
			rest = chopprefix(rest, found.match)
		elseif (found = match(r"^(?<scale>1p\s*,?\s*)?(?<count>\d*)(?<kind>es|[aifed])(?<width>\d*)(?:\.(?<digits>\d+))?(?![\w.])"i, rest)) !== nothing
			value = printf_value(lowercase(found[:kind]), found[:scale] !== nothing, found[:width], found[:digits])
			value === nothing && return nothing
			append!(pieces, fill((:value, value), something(tryparse(Int, found[:count]), 1)))
			rest = chopprefix(rest, found.match)
		else
			return nothing
		end
		rest = lstrip(rest, [' ', ','])
	end
	return pieces
end

"""How @printf writes a value that Fortran writes as `kind`, such as f, in `width` columns with `digits` digits; nothing when it cannot."""
function printf_value(kind, scaled, width, digits)
	width = width == "0" ? "" : width
	kind == "a" && return isempty(width) ? "%s" : "%$width.$(width)s"
	scaled && kind in ("e", "d") && (kind = "es")
	kind == "i" && !scaled && return digits === nothing ? "%$(width)d" : "%$width.$(digits)d"
	digits === nothing && return nothing
	kind == "f" && !scaled && return "%$width.$(digits)f"
	kind == "es" && return "%$width.$(digits)E"
	return nothing
end

"""The text of a @printf as it is written between quotes."""
printf_text(text) = replace(text, '%' => "%%", '\\' => "\\\\", '"' => "\\\"", '$' => "\\\$", '\n' => "\\n")


# ---- Writing Julia ----

const KEYWORDS = Set(["baremodule", "begin", "break", "catch", "const", "continue", "do", "else", "elseif", "end", "export", "false", "finally", "for", "function", "global", "if", "import", "in", "isa", "let", "local", "macro", "main", "module", "outer", "quote", "return", "struct", "true", "try", "using", "where", "while"])

# How tightly each kind of Julia expression binds
const CONDITIONAL, OR, AND, COMPARISON, RANGE, SUM, PRODUCT, MINUS, POWER, ATOM = 20, 30, 40, 50, 55, 60, 70, 80, 90, 100

"""A piece of Julia and how tightly it binds, which says where it needs brackets."""
struct Piece
	text::String
	binds::Int
end
Piece(text) = Piece(text, ATOM)
within(piece::Piece, binds) = piece.binds < binds ? "($(piece.text))" : piece.text

const ELEMENTAL = Dict(2 => "rem", 3 => "sin", 4 => "cos", 5 => "tan", 6 => "asin", 7 => "acos", 8 => "atan", 9 => "sinh", 10 => "cosh", 11 => "tanh",
	12 => "atan", 14 => "asinh", 21 => "acosh", 22 => "atanh", 34 => "log", 35 => "log10", 37 => "trunc", 39 => "abs", 40 => "imag", 42 => "exp", 43 => "exp2",
	44 => "expm1", 48 => "isnan", 51 => "mod", 80 => "~", 81 => "&", 82 => "|", 83 => "xor", 92 => "repeat", 96 => "hypot", 105 => "rstrip",
	122 => "max", 123 => "min", 130 => "copysign", 143 => "trunc", 146 => "sqrt", 147 => "Float32", 160 => "conj", 196 => "Float64")
const NEED_MODULE = Dict("dot" => "LinearAlgebra", "norm" => "LinearAlgebra", "rand!" => "Random")

"""The procedure being written: what it gives back, where its variables are first given a value, and the loops around the statement being written."""
mutable struct Procedure
	node::Node
	table::Int
	gives::Vector{String}
	program::Bool
	declared_at::Dict{String, Int}
	after_loop::Set{Int}
	loops::Vector{Union{String, Nothing}}
end

mutable struct Translation
	tables::Dict{Int, Dict{String, Node}}
	owners::Dict{Int, Node}
	parents::Dict{Int, Int}
	changed::Dict{Int, Set{String}}
	shared::Dict{Tuple{Int, String}, String}
	reserved::Set{String}
	uses::Set{String}
	mod::Union{String, Nothing}
	procedure::Union{Procedure, Nothing}
	lines::Vector{String}
	depth::Int
	here::Int
end

untranslated(t, what) = throw(Untranslated(what, t.here))

write_line(t, text = "") = push!(t.lines, isempty(text) ? "" : "    "^t.depth * text)
function indented(write, t)
	t.depth += 1
	write()
	t.depth -= 1
end

"""The node `name` stands for, in its own table, with the name it has there."""
function meaning(t, name::Name)
	node = t.tables[name.table][name.text]
	while node.kind in (:ExternalSymbol, :GenericProcedure)
		node.kind == :GenericProcedure && untranslated(t, "the generic name $(name.text)")
		name = node[:external]
		haskey(t.tables, name.table) || untranslated(t, "the use of $(name.text)")
		node = t.tables[name.table][name.text]
	end
	return name, node
end

safe(t, text) = text in t.reserved ? text * "_" : text

"""The name the program gives a variable, or a plain one for a variable that LFortran has added."""
function own_name(t, name)
	found = match(r"^lfortran_(?:implicit_idl|implied_do)_(.*?)(?:_\w{20,})?$|^(.*)__dc\w*$|^(.*)~fpcast\w*$", name.text)
	found === nothing || return something(found[1], found[2], found[3])
	if startswith(name.text, "__lfortran_arithmetic_if_test")
		tests = sort!([other for other in keys(t.tables[name.table]) if startswith(other, "__lfortran_arithmetic_if_test")])
		return unused(t, length(tests) == 1 ? "test" : "test_$(findfirst(==(name.text), tests))")
	end
	return replace(name.text, '~' => '_')
end

"""The name in Julia of what `name` stands for."""
function name_text(t, name::Name)
	name, node = meaning(t, name)
	haskey(t.shared, (name.table, name.text)) && return t.shared[(name.table, name.text)]
	node.kind == :Function && node[:function_signature][:deftype] == :Implementation && return used_procedure(t, name, node)
	text = safe(t, own_name(t, name))
	owner = get(t.owners, name.table, nothing)
	owner !== nothing && owner.kind == :Module && owner[:name] != t.mod && return safe(t, owner[:name]) * "." * text
	return text
end

"""The name of a procedure, which is taken from its module when that is another."""
function used_procedure(t, name, node)
	owner, text = get(t.owners, name.table, nothing), procedure_name(t, node)
	owner !== nothing && owner.kind == :Module && owner[:name] != t.mod && push!(t.uses, "using $(t.mod === nothing ? "." : "..")$(safe(t, owner[:name])): $text")
	return text
end

"""The name of a procedure, with ! when it changes an array it is given."""
function procedure_name(t, node)
	text = safe(t, node[:name])
	changes = any(argument -> argument[:v].text in changed_by(t, node) && in_place(t, argument), node[:args])
	return changes ? text * "!" : text
end

# ---- Types ----

plain_type(type) = type !== nothing && type.kind in (:Allocatable, :Pointer) ? plain_type(type[:type]) : type
type_of(t, node) = node.kind == :Var ? type_of_name(t, node[:v]) : plain_type(node[:type])
function type_of_name(t, name)
	node = last(meaning(t, name))
	return node.kind == :Variable ? plain_type(node[:type]) : nothing
end
is_array(t, node) = (type = type_of(t, node); type !== nothing && type.kind == :Array)
element(type) = type.kind == :Array ? plain_type(type[:type]) : type
dimensions(t, node) = type_of(t, node)[:dims]
is_allocatable(t, node) = node.kind == :Var && last(meaning(t, node[:v]))[:type].kind == :Allocatable

function type_text(t, type, variable = nothing)
	type = element(type)
	type.kind == :Integer && return "Int$(8 * type[:kind])"
	type.kind == :Real && type[:kind] in (4, 8) && return "Float$(8 * type[:kind])"
	type.kind == :Complex && type[:kind] in (4, 8) && return "ComplexF$(8 * type[:kind])"
	type.kind == :Logical && return "Bool"
	type.kind == :String && return "String"
	type.kind == :StructType && variable !== nothing && variable[:type_declaration] !== nothing && return name_text(t, variable[:type_declaration])
	untranslated(t, "the type $(type.kind)$(type[:kind] === nothing ? "" : " of kind $(type[:kind])")")
end

# ---- Expressions ----

is_constant(node) = node !== nothing && node.kind in (:IntegerConstant, :RealConstant, :LogicalConstant, :StringConstant, :ComplexConstant)
is_convertible(node) = node.kind == :Cast && node[:kind] in (:IntegerToReal, :RealToReal, :IntegerToComplex, :RealToComplex, :IntegerToInteger, :ComplexToComplex)

function real_text(number, kind)
	value = parse(Float64, string(number))
	isfinite(value) || return kind == 4 ? (isnan(value) ? "NaN32" : value > 0 ? "Inf32" : "-Inf32") : repr(value)
	return kind == 4 ? repr(parse(Float32, string(number))) : repr(value)
end

string_text(text) = repr(text)

"""An expression whose conversions are left to Julia, where what it is given to has a type already: a typed variable or the other side of an operation."""
unconverted(node) = is_convertible(node) ? unconverted(node[:arg]) : node

function expression(t, node)
	kind = node.kind
	if kind == :Var
		variable = last(meaning(t, node[:v]))
		symbol = t.tables[node[:v].table][node[:v].text]
		symbol.kind == :ExternalSymbol && provided(something(symbol[:module_name], "")) && variable.kind == :Variable && variable[:value] !== nothing && return expression(t, variable[:value])
		return Piece(name_text(t, node[:v]))
	elseif kind == :IntegerConstant
		return Piece(string(node[:n]), node[:n] < 0 ? MINUS : ATOM)
	elseif kind == :RealConstant
		text = real_text(node[:r], node[:type][:kind])
		return Piece(text, startswith(text, '-') ? MINUS : ATOM)
	elseif kind == :LogicalConstant
		return Piece(string(node[:value]))
	elseif kind == :StringConstant
		return Piece(string_text(node[:s]))
	elseif kind == :ComplexConstant
		return Piece("complex($(real_text(node[:re], node[:type][:kind])), $(real_text(node[:im], node[:type][:kind])))")
	elseif kind == :ComplexConstructor
		return Piece("complex($(expression(t, node[:re]).text), $(expression(t, node[:im]).text))")
	elseif kind == :ComplexRe || kind == :ComplexIm
		return Piece((kind == :ComplexRe ? "real" : "imag") * dot(t, node) * "($(expression(t, node[:arg]).text))")
	elseif kind in (:IntegerBinOp, :RealBinOp, :ComplexBinOp, :UnsignedIntegerBinOp)
		return operation(t, node)
	elseif kind in (:IntegerCompare, :RealCompare, :ComplexCompare, :LogicalCompare, :StringCompare)
		return comparison(t, node)
	elseif kind == :LogicalBinOp
		return logical(t, node)
	elseif kind == :LogicalNot
		inside = expression(t, node[:arg])
		return is_array(t, node) ? Piece(".!" * within(inside, ATOM), MINUS) : Piece("!" * within(inside, ATOM), MINUS)
	elseif kind in (:IntegerUnaryMinus, :RealUnaryMinus, :ComplexUnaryMinus)
		return Piece((is_array(t, node) ? ".-" : "-") * within(expression(t, node[:arg]), MINUS + 1), MINUS)
	elseif kind == :IntegerBitNot
		return Piece("~" * within(expression(t, node[:arg]), ATOM), MINUS)
	elseif kind == :Cast
		return conversion(t, node)
	elseif kind == :ArrayItem || kind == :ArraySection
		return Piece(indexed(t, node))
	elseif kind == :ArrayPhysicalCast
		return expression(t, node[:arg])
	elseif kind == :ArrayBroadcast
		return expression(t, node[:array])
	elseif kind == :ArraySize
		array = expression(t, node[:v]).text
		node[:dim] === nothing || return Piece(length(dimensions(t, node[:v])) == 1 ? "length($array)" : "size($array, $(expression(t, node[:dim]).text))")
		return Piece("length($array)")
	elseif kind == :ArrayBound
		return array_bound(t, node)
	elseif kind == :ArrayConstant
		return array_constant(t, node)
	elseif kind == :ArrayConstructor
		return array_constructor(t, node)
	elseif kind == :ArrayReshape
		array, shape = expression(t, node[:array]).text, node[:shape]
		shape.kind == :ArrayPhysicalCast && (shape = shape[:arg])
		sizes = shape.kind == :ArrayConstant ? join(constant_values(t, shape), ", ") : shape.kind == :ArrayConstructor ? join((expression(t, size).text for size in shape[:args]), ", ") : expression(t, shape).text * "..."
		return Piece("reshape($array, $sizes)")
	elseif kind == :ImpliedDoLoop
		return Piece("[$(implied_loop(t, node))]")
	elseif kind == :StructInstanceMember
		return Piece(within(expression(t, node[:v]), ATOM) * "." * first(meaning(t, node[:m])).text)
	elseif kind == :StructConstructor || kind == :StructConstant
		return Piece("$(name_text(t, node[:dt_sym]))($(join((expression(t, argument[:value]).text for argument in node[:args]), ", ")))")
	elseif kind == :FunctionCall
		return function_call(t, node)
	elseif kind == :IntrinsicElementalFunction
		return elemental(t, node)
	elseif kind == :IntrinsicArrayFunction
		return array_function(t, node)
	elseif kind == :TypeInquiry
		return inquiry(t, node)
	elseif kind == :StringConcat
		return Piece(within(expression(t, node[:left]), PRODUCT) * " * " * within(expression(t, node[:right]), PRODUCT + 1), PRODUCT)
	elseif kind == :StringSection
		bounds = expression(t, node[:start]).text * ":" * expression(t, node[:end]).text
		return Piece("$(within(expression(t, node[:arg]), ATOM))[$bounds]")
	elseif kind == :StringItem
		return Piece("string($(within(expression(t, node[:arg]), ATOM))[$(expression(t, node[:idx]).text)])")
	elseif kind == :StringLen
		return Piece("length($(expression(t, node[:arg]).text))")
	elseif kind == :IntrinsicImpureFunction && node[:impure_intrinsic_id] == 2
		return Piece("!isempty($(expression(t, node[:args][1]).text))", MINUS)
	end
	untranslated(t, "the expression $kind")
end

"""A dot after the name of a function that works element by element."""
dot(t, node) = is_array(t, node) ? "." : ""

"""The two sides of an operation: Julia converts one to the type of the other, so a conversion is written only when both sides have one."""
function sides(t, node)
	left, right = node[:left], node[:right]
	needed(side) = side.kind == :ArrayBroadcast ? needed(side[:array]) : is_convertible(side) && !is_constant(unconverted(side))
	bare(side) = side.kind == :ArrayBroadcast ? unconverted(side[:array]) : unconverted(side)
	converted(side) = side.kind == :ArrayBroadcast ? converted(side[:array]) : is_convertible(side)
	converted(right) && !converted(left) && return left, bare(right)
	converted(left) && !converted(right) && return bare(left), right
	converted(left) && converted(right) && return needed(left) ? (left, bare(right)) : (bare(left), right)
	return left, right
end

function operation(t, node)
	symbol, binds = Dict(:Add => ("+", SUM), :Sub => ("-", SUM), :Mul => ("*", PRODUCT), :Div => (node.kind == :IntegerBinOp ? "÷" : "/", PRODUCT), :Pow => ("^", POWER),
		:BitAnd => ("&", PRODUCT), :BitOr => ("|", SUM))[node[:op]]
	left, right = sides(t, node)
	left, right = expression(t, left), expression(t, right)
	is_array(t, node) && (symbol = "." * symbol)
	node[:op] == :Pow && return Piece(within(left, POWER + 1) * symbol * within(right, POWER), POWER)
	return Piece("$(within(left, binds)) $symbol $(within(right, binds + 1))", binds)
end

const COMPARE = Dict(:Eq => "==", :NotEq => "!=", :Lt => "<", :LtE => "<=", :Gt => ">", :GtE => ">=")

function comparison(t, node)
	symbol = COMPARE[node[:op]]
	is_array(t, node) && (symbol = "." * symbol)
	if node.kind == :StringCompare  # Fortran compares texts without the spaces at their end
		without_end(side) = side.kind == :StringConstant ? string_text(rstrip(side[:s])) : "rstrip($(expression(t, side).text))"
		return Piece("$(without_end(node[:left])) $symbol $(without_end(node[:right]))", COMPARISON)
	end
	left, right = sides(t, node)
	return Piece("$(within(expression(t, left), COMPARISON + 1)) $symbol $(within(expression(t, right), COMPARISON + 1))", COMPARISON)
end

function logical(t, node)
	left, right = expression(t, node[:left]), expression(t, node[:right])
	if is_array(t, node)
		symbol = Dict(:And => ".&", :Or => ".|", :Eqv => ".==", :NEqv => ".!=")[node[:op]]
		return Piece("$(within(left, ATOM)) $symbol $(within(right, ATOM))", COMPARISON)
	end
	symbol, binds = Dict(:And => ("&&", AND), :Or => ("||", OR), :Eqv => ("==", COMPARISON), :NEqv => ("!=", COMPARISON), :Xor => ("!=", COMPARISON))[node[:op]]
	return Piece("$(within(left, binds)) $symbol $(within(right, binds + 1))", binds)
end

function conversion(t, node)
	kind, argument = node[:kind], node[:arg]
	type = element(node[:type])
	kind in (:IntegerToReal, :RealToReal) && is_constant(argument) && return Piece(real_text(argument.kind == :IntegerConstant ? argument[:n] : argument[:r], type[:kind]))
	inside = expression(t, argument).text
	kind == :RealToInteger && return Piece("trunc$(dot(t, node))($(type_text(t, type)), $inside)")
	kind == :ComplexToReal && return Piece("real$(dot(t, node))($inside)")
	kind in (:LogicalToInteger, :IntegerToLogical) || is_convertible(node) || untranslated(t, "the conversion $kind")
	return Piece("$(type_text(t, type))$(dot(t, node))($inside)")
end

"""An index of Fortran as one of Julia, where every array starts at 1."""
function index_text(t, node, start)
	node === nothing && return nothing
	shift = start === nothing ? 0 : start.kind == :IntegerConstant ? 1 - start[:n] : nothing
	start !== nothing && start.kind == :IntegerUnaryMinus && start[:value] !== nothing && (shift = 1 - start[:value][:n])
	shift === nothing && return "$(within(expression(t, node), SUM)) - $(within(expression(t, start), SUM + 1)) + 1"
	shift == 0 && return expression(t, node).text
	node.kind == :IntegerConstant && return string(node[:n] + shift)
	if node.kind == :IntegerBinOp && node[:op] in (:Add, :Sub) && node[:right].kind == :IntegerConstant
		shift += node[:op] == :Add ? node[:right][:n] : -node[:right][:n]
		node = node[:left]
		shift == 0 && return expression(t, node).text
	end
	return "$(within(expression(t, node), SUM)) $(shift > 0 ? "+" : "-") $(abs(shift))"
end

function indexed(t, node)
	array = expression(t, node[:v])
	starts = [dimension[:start] for dimension in dimensions(t, node[:v])]
	indices = map(zip(node[:args], starts)) do (index, start)
		if node.kind == :ArraySection && (index[:step] !== nothing || index[:left] !== nothing)
			left, right = whole_bound(t, node, index[:left], :LBound), whole_bound(t, node, index[:right], :UBound)
			left === nothing && right === nothing && (index[:step] === nothing || is_one(index[:step])) && return ":"
			from = left === nothing ? "begin" : index_text(t, left, start)
			to = right === nothing ? "end" : index_text(t, right, start)
			index[:step] === nothing || is_one(index[:step]) || return "$from:$(expression(t, index[:step]).text):$to"
			return "$from:$to"
		end
		is_array(t, index[:right]) && start !== nothing && !is_one(start) && untranslated(t, "a list of indices in an array that does not start at 1")
		return index_text(t, index[:right], start)
	end
	return "$(within(array, ATOM))[$(join(indices, ", "))]"
end

is_one(node) = node.kind == :IntegerConstant && node[:n] == 1

"""A bound of a section, or nothing when it is that of the array itself."""
whole_bound(t, node, bound, which) = bound !== nothing && bound.kind == :ArrayBound && bound[:bound] == which && bound[:v].kind == :Var && node[:v].kind == :Var && bound[:v][:v] == node[:v][:v] ? nothing : bound

function array_bound(t, node)
	dimension = node[:dim] !== nothing && node[:dim].kind == :IntegerConstant ? node[:dim][:n] : untranslated(t, "a bound of an array along a dimension not known beforehand")
	array = dimensions(t, node[:v])
	start = array[dimension][:start]
	node[:bound] == :LBound && return start === nothing ? Piece("1") : expression(t, start)
	size = length(array) == 1 ? "length($(expression(t, node[:v]).text))" : "size($(expression(t, node[:v]).text), $dimension)"
	start === nothing || is_one(start) && return Piece(size)
	return start === nothing ? Piece(size) : Piece("$size + $(within(expression(t, start), SUM + 1)) - 1", SUM)
end

"""The values of an array written in the program, as Julia writes them."""
function constant_values(t, node)
	type = element(node[:type])
	type.kind == :String && untranslated(t, "a constant array of texts")
	julia = Dict(:Integer => Dict(1 => Int8, 2 => Int16, 4 => Int32, 8 => Int64), :Real => Dict(4 => Float32, 8 => Float64), :Logical => Dict(1 => Int8, 4 => Int32), :Complex => Dict(4 => ComplexF32, 8 => ComplexF64))
	number = get(get(julia, type.kind, Dict()), type[:kind], nothing)
	number === nothing && untranslated(t, "a constant array of $(type.kind)")
	values = reinterpret(number, node[:data])
	type.kind == :Logical && return [string(value != 0) for value in (length(node[:data]) == prod(d -> d[:length][:n], node[:type][:dims]) ? node[:data] : values)]
	return repr.(collect(values))
end

function array_constant(t, node)
	values, sizes = constant_values(t, node), [dimension[:length][:n] for dimension in node[:type][:dims]]
	type = element(node[:type])
	allequal(values) && length(values) > 4 && return Piece("fill($(first(values)), $(join(sizes, ", ")))")
	list = type.kind == :Real && type[:kind] == 4 ? "Float32[" * join(chopsuffix.(values, "f0"), ", ") * "]" : "[" * join(values, ", ") * "]"
	return Piece(length(sizes) == 1 ? list : "reshape($list, $(join(sizes, ", ")))")
end

"""The inside of a list that an implied loop makes."""
function implied_loop(t, node)
	length(node[:values]) == 1 || untranslated(t, "an implied loop over several values")
	inside = node[:values][1]
	range = range_text(t, node[:start], node[:end], node[:increment])
	inside.kind == :ImpliedDoLoop && untranslated(t, "implied loops one inside another")
	return "$(expression(t, inside).text) for $(expression(t, node[:var]).text) in $range"
end

function array_constructor(t, node)
	values = node[:args]
	length(values) == 1 && values[1].kind == :ImpliedDoLoop && values[1][:values][1].kind != :ImpliedDoLoop && return expression(t, values[1])
	any(value -> value.kind == :ImpliedDoLoop && value[:values][1].kind == :ImpliedDoLoop, values) && untranslated(t, "implied loops one inside another")
	apart = any(value -> value.kind == :ImpliedDoLoop || is_array(t, value), values)
	return Piece("[" * join((expression(t, value).text for value in values), apart ? "; " : ", ") * "]")
end

function inquiry(t, node)
	name = Dict(155 => "eps", 157 => "floatmin", 161 => element(node[:arg_type]).kind == :Integer ? "typemax" : "floatmax")
	haskey(name, node[:inquiry_id]) && return Piece("$(name[node[:inquiry_id]])($(type_text(t, node[:arg_type])))")
	node[:value] === nothing && untranslated(t, "a question about a type")
	return expression(t, node[:value])
end

function elemental(t, node)
	id, arguments = node[:intrinsic_id], filter(!isnothing, node[:args])
	d = dot(t, node)
	piece(number) = expression(t, arguments[number])
	texts() = join((expression(t, argument).text for argument in arguments), ", ")
	id == 103 && return Piece(within(piece(1), PRODUCT) * " *$d " * within(piece(2), PRODUCT + 1), PRODUCT)
	id in (150, 151, 190, 148, 149) && return Piece("$(id == 150 ? "floor" : id == 151 ? "ceil" : "trunc")$d($(type_text(t, node[:type])), $(piece(1).text))")
	id in (141, 142) && return Piece("round$d($(type_text(t, node[:type])), $(piece(1).text), RoundNearestTiesAway)")
	id == 144 && return Piece("round$d($(piece(1).text), RoundNearestTiesAway)")
	id == 60 && return is_array(t, node) ? Piece("ifelse.($(piece(3).text), $(piece(1).text), $(piece(2).text))") : Piece("$(within(piece(3), OR)) ? $(within(piece(1), OR)) : $(within(piece(2), OR))", CONDITIONAL)
	id == 145 && return Piece("max$d($(within(piece(1), SUM)) $d- $(within(piece(2), SUM + 1)), 0)")
	id == 104 && return Piece("length$d(rstrip$d($(piece(1).text)))")
	id in (106, 109) && return Piece("Int($(within(piece(1), ATOM))[1])")
	id in (107, 108) && return Piece("string(Char($(piece(1).text)))")
	id in (62, 64) && return Piece("$(within(piece(1), ATOM)) $(id == 62 ? ">>>" : "<<") $(within(piece(2), ATOM))", PRODUCT)
	if id == 67  # towards the left, or towards the right when negative, always with zeros
		by, whole = arguments[2], within(piece(1), ATOM)
		by.kind == :IntegerConstant && return Piece("$whole $(by[:n] < 0 ? ">>>" : "<<") $(abs(by[:n]))", PRODUCT)
		by = within(piece(2), ATOM)
		return is_array(t, node) ? untranslated(t, "ishft of an array by a variable number of bits") : Piece("$by >= 0 ? $whole << $by : $whole >>> -$by", CONDITIONAL)
	end
	id == 86 && return Piece("isodd($(within(piece(1), ATOM)) >> $(within(piece(2), ATOM)))")
	if id == 95
		back = length(arguments) > 2 && arguments[3].kind == :LogicalConstant && arguments[3][:value] === true
		return Piece("first(something($(back ? "findlast" : "findfirst")($(piece(2).text), $(piece(1).text)), 0:0))")
	end
	id == 165 && return Piece("$(element(type_of(t, arguments[1])).kind == :Complex ? "real" : type_text(t, node[:type]))$d($(piece(1).text))")
	id == 191 && return Piece("$(piece(1).text) !== nothing", COMPARISON)
	haskey(ELEMENTAL, id) || untranslated(t, "the function number $id of LFortran")
	name = ELEMENTAL[id]
	name in ("&", "|") && return Piece("$(within(piece(1), ATOM)) $d$name $(within(piece(2), ATOM))", PRODUCT)
	return Piece("$name$d($(texts()))")
end

function array_function(t, node)
	id, arguments = node[:arr_intrinsic_id], filter(!isnothing, node[:args])
	piece(number) = expression(t, arguments[number])
	rank(number) = length(dimensions(t, arguments[number]))
	is_mask(argument) = element(type_of(t, argument)).kind == :Logical
	if id in (7, 9, 11, 14, 0, 1, 19)
		name = Dict(7 => "maximum", 9 => "minimum", 11 => "prod", 14 => "sum", 0 => "any", 1 => "all", 19 => "count")[id]
		array, rest = piece(1).text, arguments[2:end]
		if id in (7, 9, 11, 14) && (at = findfirst(is_mask, rest)) !== nothing
			length(rest) == 1 || untranslated(t, "$name along a dimension of the elements chosen by a condition")
			return Piece("$name($(within(piece(1), ATOM))[$(expression(t, rest[at]).text)])")
		end
		isempty(rest) || rank(1) == 1 || return (d = expression(t, rest[1]).text; Piece("dropdims($name($array; dims = $d); dims = $d)"))
		return Piece("$name($array)")
	elseif id == 5
		left, right = piece(1), piece(2)
		rank(1) == 1 && return Piece("transpose($(right.text)) * $(within(left, PRODUCT + 1))", PRODUCT)
		return Piece("$(within(left, PRODUCT)) * $(within(right, PRODUCT + 1))", PRODUCT)
	elseif id in (6, 8)
		name = id == 6 ? "argmax" : "argmin"
		rank(1) == 1 || length(arguments) == 1 || untranslated(t, "$name along a dimension")
		return Piece(is_array(t, node) ? rank(1) == 1 ? "[$name($(piece(1).text))]" : "collect(Tuple($name($(piece(1).text))))" : "$name($(piece(1).text))")
	elseif id == 4 && length(arguments) == 1
		return Piece("norm($(piece(1).text))")
	elseif id == 12
		return Piece("collect(size($(piece(1).text)))")
	elseif id == 16
		return Piece("transpose($(piece(1).text))")
	elseif id == 17 && length(arguments) == 2
		return Piece("$(within(piece(1), ATOM))[$(piece(2).text)]")
	elseif id == 21
		return Piece("dot($(piece(1).text), $(piece(2).text))")
	elseif id == 22 && rank(1) == 1
		return Piece("circshift($(piece(1).text), $("-" * within(piece(2), MINUS)))")
	end
	untranslated(t, "the function of arrays number $id of LFortran")
end

# ---- Calls ----

"""The arguments a procedure changes: an array in place, any other given back."""
changed_by(t, node) = get(t.changed, node.id, Set{String}())

"""An array or part of one given to a procedure, which may change it."""
function argument_text(t, argument, wanted)
	argument === nothing && return "nothing"
	inside = argument.kind == :ArrayPhysicalCast ? argument[:arg] : argument
	type = wanted === nothing ? nothing : type_of(t, wanted)
	if type !== nothing && type.kind == :Array
		if inside.kind == :ArrayItem  # the elements from this one on
			length(type[:dims]) == 1 && length(inside[:args]) == 1 && return "@view($(chop(indexed(t, inside))):end])"
			untranslated(t, "an element of an array given for an array")
		end
		given = length(type_of(t, inside)[:dims])
		given == length(type[:dims]) || (length(type[:dims]) == 1 && inside.kind == :Var && return "vec($(expression(t, inside).text))") || untranslated(t, "an array given for one of other dimensions")
	end
	text = expression(t, inside).text
	return inside.kind == :ArraySection ? "@view($text)" : text
end

"""The procedure a call calls, and its arguments in pairs: those of the procedure, or nothing for one given by its caller, and those of the call."""
function call_parts(t, node)
	name, called = meaning(t, node[:name])
	arguments = [argument[:value] for argument in node[:args]]
	called.kind == :Function || return called, name_text(t, node[:name]), [(nothing, argument) for argument in arguments]
	while !isempty(arguments) && last(arguments) === nothing  # an optional argument not given is `nothing` in Julia
		pop!(arguments)
	end
	text = called[:function_signature][:deftype] == :Implementation ? used_procedure(t, name, called) : name_text(t, node[:name])
	return called, text, collect(zip(called[:args], arguments))
end

const OPENMP = Dict("omp_get_max_threads" => "Threads.nthreads()", "omp_get_num_threads" => "Threads.nthreads()", "omp_get_num_procs" => "Sys.CPU_THREADS", "omp_get_thread_num" => "Threads.threadid() - 1", "omp_get_wtime" => "time()")

function function_call(t, node)
	symbol = t.tables[node[:name].table][node[:name].text]
	original = symbol.kind == :ExternalSymbol ? symbol[:original_name] : node[:name].text
	symbol.kind == :ExternalSymbol && symbol[:module_name] == "omp_lib" && haskey(OPENMP, original) && return Piece(OPENMP[original], original == "omp_get_thread_num" ? SUM : ATOM)
	called, text, arguments = call_parts(t, node)
	if called.kind == :Function
		scalars = [wanted[:v].text for wanted in called[:args] if wanted[:v].text in changed_by(t, called) && !in_place(t, wanted)]
		isempty(scalars) || untranslated(t, "the function $text, which also changes its argument $(first(scalars))")
	end
	elementwise = is_array(t, node) && called.kind == :Function && called[:function_signature][:elemental] === true
	return Piece("$text$(elementwise ? "." : "")($(join((argument_text(t, given, elementwise ? nothing : wanted) for (wanted, given) in arguments), ", ")))")
end

function subroutine_call(t, node)
	called, text, arguments = call_parts(t, node)
	called.kind == :Function || return write_line(t, "$text($(join((argument_text(t, given, wanted) for (wanted, given) in arguments), ", ")))")
	given, back = String[], String[]
	for (wanted, argument) in arguments
		back_too = wanted[:v].text in changed_by(t, called) && !in_place(t, wanted)
		back_too && push!(back, argument.kind in (:Var, :ArrayItem, :StructInstanceMember) ? target_text(t, argument) : "_")
		back_too && only_given_back(t, called, wanted[:v].text) || push!(given, argument_text(t, argument, wanted))
	end
	write_line(t, (isempty(back) ? "" : join(back, ", ") * " = ") * "$text($(join(given, ", ")))")
end

# ---- Statements ----

target_text(t, node) = expression(t, node).text

"""Writes that the variable or element `target` takes the value `value`, with the type of a variable that has none yet."""
function assign(t, target, value)
	text = target_text(t, target)
	if target.kind == :Var && get(t.procedure.declared_at, target[:v].text, 0) == t.here
		text *= "::" * type_text(t, type_of(t, target), last(meaning(t, target[:v])))
	end
	write_line(t, "$text = $value")
end

"""An array of its own, not one that shares its elements with another."""
function own(t, node)
	inside = node.kind == :ArrayPhysicalCast ? node[:arg] : node
	text = expression(t, inside).text
	shares = inside.kind in (:Var, :ArrayReshape, :StructInstanceMember) || (inside.kind == :IntrinsicArrayFunction && inside[:arr_intrinsic_id] == 16)
	return shares ? "copy($text)" : text
end

function assignment(t, node)
	target, value = node[:target], node[:value]
	if is_array(t, target)
		value.kind == :Cast && is_convertible(value) && (value = unconverted(value))
		if target.kind == :Var && get(t.procedure.declared_at, target[:v].text, 0) == t.here
			value.kind == :ArrayBroadcast && return write_line(t, "$(target_text(t, target)) = fill($(expression(t, value[:array]).text), $(join((expression(t, size[:length]).text for size in dimensions(t, target)), ", ")))")
			return write_line(t, "$(target_text(t, target)) = $(own(t, value))")
		elseif is_allocatable(t, target) && is_array(t, value) && value.kind != :ArrayBroadcast
			value.kind == :Var && any(dimension -> dimension[:start] !== nothing && !is_one(dimension[:start]), dimensions(t, value)) && untranslated(t, "an allocatable array given one that does not start at 1")
			target[:v].text in (argument[:v].text for argument in something(t.procedure.node[:args], [])) || return write_line(t, "$(target_text(t, target)) = $(own(t, value))")
		end
		value.kind == :ArrayBroadcast && (value = unconverted(value[:array]))
		change = added(t, target, value)
		return write_line(t, change === nothing ? "$(target_text(t, target)) .= $(expression(t, value).text)" : "$(target_text(t, target)) .$change")
	end
	if target.kind in (:StringSection, :StringItem)  # texts do not change in Julia: a new one is made of the parts
		whole = expression(t, target[:arg]).text
		from, to = target.kind == :StringItem ? (target[:idx], target[:idx]) : (target[:start], target[:end])
		known = from.kind == to.kind == :IntegerConstant
		first_part = known ? (from[:n] == 1 ? "" : "$whole[1:$(from[:n] - 1)] * ") : "$whole[1:$(within(expression(t, from), SUM)) - 1] * "
		size = known ? string(to[:n] - from[:n] + 1) : "$(within(expression(t, to), SUM)) - $(within(expression(t, from), SUM + 1)) + 1"
		text = expression(t, value).text
		middle = known && value.kind == :StringConstant ? string_text(rpad(first(value[:s], to[:n] - from[:n] + 1), to[:n] - from[:n] + 1)) : "rpad(first($text, $size), $size)"
		return write_line(t, "$whole = $first_part$middle * $whole[$(known ? to[:n] + 1 : "$(within(expression(t, to), SUM)) + 1"):end]")
	end
	type = type_of(t, target)
	if type !== nothing && type.kind == :String
		return assign(t, target, fixed_text(t, target, value.kind == :StringConstant ? value[:s] : nothing, expression(t, value).text))
	elseif type !== nothing && type.kind == :StructType
		return assign(t, target, value.kind in (:StructConstructor, :FunctionCall) ? expression(t, value).text : "deepcopy($(expression(t, value).text))")
	end
	typed = target.kind != :Var || !(target[:v].text in (argument[:v].text for argument in something(t.procedure.node[:args], [])))
	change = type_of(t, value) !== nothing && value.kind != :Cast && !(target.kind == :Var && get(t.procedure.declared_at, target[:v].text, 0) == t.here) ? added(t, target, value) : nothing
	change === nothing || return write_line(t, "$(target_text(t, target)) $change")
	assign(t, target, expression(t, typed ? unconverted(value) : value).text)
end

"""For `x = x + y`, what `x += y` has after x; nothing when `value` is not an operation on `target` itself."""
function added(t, target, value)
	value.kind in (:IntegerBinOp, :RealBinOp, :ComplexBinOp) && value[:op] in (:Add, :Sub, :Mul, :Div) || return nothing
	left, right = sides(t, value)
	left.kind == target.kind && target_text(t, left) == target_text(t, target) || return nothing
	symbol = Dict(:Add => "+", :Sub => "-", :Mul => "*", :Div => value.kind == :IntegerBinOp ? "÷" : "/")[value[:op]]
	return "$symbol= $(expression(t, right).text)"
end

"""A text as long as the variable it goes to, as in Fortran: cut, or with spaces at its end."""
function fixed_text(t, target, constant, text)
	target.kind == :Var || target.kind in (:ArrayItem, :StructInstanceMember) || untranslated(t, "a change of a part of a text")
	is_allocatable(t, target) && return text
	size = type_of(t, target)[:len]
	size === nothing && return text
	size.kind == :IntegerConstant && constant !== nothing && return string_text(rpad(first(constant, size[:n]), size[:n]))
	size = expression(t, size).text
	return "rpad(first($text, $size), $size)"
end

function statements(t, list)
	for (number, node) in enumerate(list)
		# In old Fortran LFortran writes the space that starts a line of values as a statement of its own
		node.kind == :FileWrite && node[:end] !== nothing && number < length(list) && list[number+1].kind == :FileWrite && only_space(node) && continue
		statement(t, node)
	end
end

function only_space(node)
	values = something(node[:values], [])
	length(values) == 1 && values[1].kind == :StringFormat && (values[1][:fmt] === nothing ? (values = something(values[1][:args], [])) : return false)
	return length(values) == 1 && values[1].kind == :StringConstant && values[1][:s] == " "
end

function statement(t, node)
	outside = t.here
	t.here = node.id
	kind = node.kind
	if kind == :Assignment
		assignment(t, node)
	elseif kind == :If
		if_statement(t, node, "if")
	elseif kind == :DoLoop
		do_loop(t, node)
	elseif kind == :WhileLoop
		in_loop(t, node, "while $(expression(t, node[:test]).text)")
	elseif kind == :Exit || kind == :Cycle
		inner = isempty(t.procedure.loops) ? nothing : last(t.procedure.loops)
		node[:stmt_name] === nothing || node[:stmt_name] == inner || node[:stmt_name] in t.procedure.loops || untranslated(t, "an exit from the block $(node[:stmt_name])")
		if node[:stmt_name] === nothing || node[:stmt_name] == inner
			write_line(t, kind == :Exit ? "break" : "continue")
		else
			write_line(t, "@goto $(kind == :Exit ? "after" : "next")_$(node[:stmt_name])")
		end
	elseif kind == :Select
		select_case(t, node)
	elseif kind == :SubroutineCall
		subroutine_call(t, node)
	elseif kind == :IntrinsicImpureSubroutine
		intrinsic_subroutine(t, node)
	elseif kind == :Print
		print_values(t, node[:text], "", true)
		after_implied(t, node[:text])
	elseif kind == :FileWrite
		file_write(t, node)
		after_implied(t, node[:values])
	elseif kind == :GoTo
		write_line(t, "@goto label_$(node[:target_id])")
	elseif kind == :GoToTarget
		write_line(t, "@label label_$(node[:id])")
	elseif kind == :Return
		write_line(t, return_text(t))
	elseif kind == :Stop || kind == :ErrorStop
		stop_program(t, node)
	elseif kind == :Allocate
		foreach(argument -> allocate(t, argument), node[:args])
	elseif kind == :ExplicitDeallocate || kind == :ImplicitDeallocate
		for variable in node[:vars]
			is_array(t, variable) && write_line(t, "$(target_text(t, variable)) = $(empty_array(t, type_of(t, variable), last(meaning(t, variable[:v]))))")
		end
	elseif kind == :Where
		where_statement(t, node, nothing)
	elseif kind in (:DoConcurrentLoop, :ForAllSingle, :ForAll)
		concurrent_loop(t, node)
	elseif kind == :OMPRegion
		parallel_loop(t, node)
	elseif kind == :Associate && node[:value].kind == :FunctionPointerCast
		nothing  # a procedure given as an argument is called by its own name
	elseif kind in (:Nullify, :Associate)
		untranslated(t, "pointers")
	else
		untranslated(t, "the statement $(statement_name(kind))")
	end
	t.here = outside
end

"""Gives the variable of a loop in a list of values, when the program reads it afterwards, the value the loop leaves it."""
function after_implied(t, values)
	list = values isa Node ? something(get(values.fields, :args, nothing), []) : something(values, [])
	length(list) == 1 && list[1].kind == :StringFormat && (list = something(list[1][:args], []))
	for (number, node) in enumerate(list)
		node.kind == :ImpliedDoLoop && outside_loops(list[number+1:end], node[:var][:v]) && untranslated(t, "a variable read after a loop over it in the same list of values")
	end
	walk(values) do node
		node.kind == :ImpliedDoLoop && t.here in t.procedure.after_loop || return
		to, step = node[:end], something(node[:increment], Node(:IntegerConstant, Dict(:n => 1), 0))
		is_one(step) || untranslated(t, "a loop in a list of values, whose variable is read after it, with a step other than 1")
		write_line(t, "$(target_text(t, node[:var])) = $(to.kind == :IntegerConstant ? string(to[:n] + 1) : within(expression(t, to), SUM) * " + 1")  # as the loop in the list leaves it")
	end
end

statement_name(kind) = get(Dict(:FileRead => "READ", :FileOpen => "OPEN", :FileClose => "CLOSE", :FileInquire => "INQUIRE", :FileRewind => "REWIND", :FileBackspace => "BACKSPACE", :AssociateBlockCall => "ASSOCIATE", :BlockCall => "BLOCK", :SelectType => "SELECT TYPE", :FileWrite => "WRITE"), kind, string(kind))

function if_statement(t, node, word)
	write_line(t, "$word $(expression(t, node[:test]).text)")
	indented(() -> statements(t, node[:body]), t)
	rest = node[:orelse]
	if rest !== nothing && length(rest) == 1 && rest[1].kind == :If
		return if_statement(t, rest[1], "elseif")
	elseif rest !== nothing && !isempty(rest)
		write_line(t, "else")
		indented(() -> statements(t, rest), t)
	end
	write_line(t, "end")
end

function range_text(t, from, to, step)
	first, last = within(expression(t, unconverted(from)), RANGE + 1), within(expression(t, unconverted(to)), RANGE + 1)
	step === nothing || is_one(step) && return "$first:$last"
	return step === nothing ? "$first:$last" : "$first:$(within(expression(t, step), RANGE + 1)):$last"
end

function mentions(node, kind, name)
	found = false
	walk(node) do inner
		inner.kind == kind && inner[:stmt_name] == name && (found = true)
	end
	return found
end

"""Writes a loop with its body, and the labels that an exit from a loop inside it goes to."""
function in_loop(t, node, opening; before = String[])
	name = node[:name]
	write_line(t, opening)
	push!(t.procedure.loops, name)
	indented(t) do
		foreach(line -> write_line(t, line), before)
		statements(t, node[:body])
		name !== nothing && goes_to(node, :Cycle, name) && write_line(t, "@label next_$name")
	end
	pop!(t.procedure.loops)
	write_line(t, "end")
	name !== nothing && goes_to(node, :Exit, name) && write_line(t, "@label after_$name")
end

"""Whether a loop inside `loop` leaves it, or starts its next turn, by its name."""
function goes_to(loop, kind, name)
	found = false
	walk(loop) do inner
		inner !== loop && inner.kind in (:DoLoop, :WhileLoop) && mentions(inner, kind, name) && (found = true)
	end
	return found
end

function do_loop(t, node)
	head = node[:head]
	variable, step = head[:v], something(head[:increment], Node(:IntegerConstant, Dict(:n => 1), 0))
	element(type_of(t, variable)).kind == :Integer || untranslated(t, "a loop over real numbers")
	name = target_text(t, variable)
	node.id in t.procedure.after_loop || return in_loop(t, node, "for $name in $(range_text(t, head[:start], head[:end], step))")
	# Fortran gives the variable of a loop one more step when the loop ends, and lets the program read it
	occursin('.', name) && untranslated(t, "a loop over a variable of a module")
	size = step.kind == :IntegerConstant ? step[:n] : step[:value] !== nothing ? step[:value][:n] : untranslated(t, "a loop whose variable is read after it, with a step not known beforehand")
	from, to = expression(t, unconverted(head[:start])).text, expression(t, unconverted(head[:end]))
	last = head[:end].kind == :IntegerConstant ? string(head[:end][:n] + size) : "$(within(to, SUM)) $(size > 0 ? "+" : "-") $(abs(size))"
	write_line(t, "$name = $from")
	in_loop(t, node, "for outer $name in $(size == 1 ? "$from:$last" : "$from:$size:$last")"; before = ["$name $(size > 0 ? ">" : "<") $(within(to, COMPARISON + 1)) && break  # one step past the end, as in Fortran"])
end

function select_case(t, node)
	test = node[:test]
	text = type_of(t, test).kind == :String
	value = text ? "rstrip($(expression(t, test).text))" : within(expression(t, test), COMPARISON + 1)
	if test.kind != :Var
		value = unused(t, "chosen")
		write_line(t, "$value = $(text ? "rstrip($(expression(t, test).text))" : expression(t, test).text)")
	end
	constant(node) = node.kind == :StringConstant ? string_text(rstrip(node[:s])) : expression(t, node).text
	word = "if"
	for case in node[:body]
		if case.kind == :CaseStmt
			tests = constant.(case[:test])
			condition = length(tests) == 1 ? "$value == $(tests[1])" : "$value in ($(join(tests, ", ")))"
		elseif case.kind == :CaseStmt_Range
			from, to = case[:start], case[:end]
			condition = from === nothing ? "$value <= $(constant(to))" : to === nothing ? "$value >= $(constant(from))" : "$(constant(from)) <= $value <= $(constant(to))"
		else
			untranslated(t, "the case $(case.kind)")
		end
		write_line(t, "$word $condition")
		indented(() -> statements(t, case[:body]), t)
		word = "elseif"
	end
	if !isempty(something(node[:default], []))
		word == "if" && return statements(t, node[:default])
		write_line(t, "else")
		indented(() -> statements(t, node[:default]), t)
	end
	word == "if" || write_line(t, "end")
end

function intrinsic_subroutine(t, node)
	id, arguments = node[:sub_intrinsic_id], node[:args]
	if id == 0
		type = type_text(t, type_of(t, arguments[1]))
		is_array(t, arguments[1]) || return assign(t, arguments[1], type == "Float64" ? "rand()" : "rand($type)")
		return write_line(t, "rand!($(argument_text(t, arguments[1], nothing)))")
	elseif id == 1 || id == 2
		return write_line(t, "# random_seed: Julia chooses its own random numbers each time it starts")
	elseif id == 7
		return assign(t, arguments[1], "time()")
	elseif id == 9
		long = any(argument -> argument.kind != :IntegerConstant && element(type_of(t, argument))[:kind] == 8, arguments)
		values = long ? ["round(Int, 1.0e9 * time())", "1000000000", "typemax(Int64)"] : ["round(Int, 1000 * time()) % typemax(Int32)", "1000", "typemax(Int32)"]
		for (argument, value) in zip(arguments, values)
			argument === nothing || is_constant(argument) || assign(t, argument, value)
		end
		return
	elseif id == 11
		write_line(t, "$(target_text(t, arguments[2])) = $(target_text(t, arguments[1]))")
		return write_line(t, "$(target_text(t, arguments[1])) = $(empty_array(t, type_of(t, arguments[1]), nothing))")
	end
	untranslated(t, "the subroutine $(get(Dict(3 => "get_command", 4 => "get_environment_variable", 5 => "execute_command_line", 6 => "get_command_argument", 10 => "date_and_time", 12 => "mvbits"), id, "number $id of LFortran"))")
end

function stop_program(t, node)
	code = node[:code]
	failed = node.kind == :ErrorStop
	if code !== nothing && type_of(t, code).kind == :String
		write_line(t, "println(stderr, $(expression(t, code).text))")
		return write_line(t, "exit($(failed ? 1 : 0))")
	end
	write_line(t, "exit($(code === nothing ? (failed ? "1" : "") : expression(t, code).text))")
end

function allocate(t, argument)
	variable, sizes = argument[:a], argument[:dims]
	is_array(t, variable) || return
	any(size -> size[:start] !== nothing && !is_one(size[:start]), sizes) && untranslated(t, "an allocatable array that does not start at 1")
	write_line(t, "$(target_text(t, variable)) = $(new_array(t, last(meaning(t, variable[:v])), sizes))")
end

"""A new array of the element type of `variable`, filled with zeros, empty texts or structures of its kind."""
function new_array(t, variable, sizes)
	type, lengths = type_text(t, plain_type(variable[:type]), variable), join((expression(t, size[:length]).text for size in sizes), ", ")
	kind = element(plain_type(variable[:type])).kind
	kind == :String && return "fill(\"\", $lengths)"
	kind == :Logical && return "fill(false, $lengths)"
	kind == :StructType && return "[$type() for _ in CartesianIndices(($lengths,))]"
	return "zeros($type, $lengths)"
end

function where_statement(t, node, outside)
	condition = expression(t, node[:test])
	mask = unused(t, "chosen")
	write_line(t, "$mask = $(outside === nothing ? condition.text : "$outside .& $(within(condition, ATOM))")")
	masked(list, name) = for inner in list
		inner.kind == :Assignment || untranslated(t, "a statement other than an assignment in WHERE")
		value = inner[:value].kind == :Cast ? unconverted(inner[:value]) : inner[:value]
		value.kind == :ArrayBroadcast ? (value = expression(t, unconverted(value[:array])).text) : (value = "$(within(expression(t, value), ATOM))[$name]")
		write_line(t, "$(target_text(t, inner[:target]))[$name] .= $value")
	end
	masked(node[:body], mask)
	rest = something(node[:orelse], [])
	isempty(rest) && return
	rest[1].kind == :Where && untranslated(t, "ELSEWHERE with a condition")
	masked(rest, ".!$mask")
end

function concurrent_loop(t, node)
	heads = node[:head] isa Vector ? node[:head] : [node[:head]]
	node[:kind] === nothing || isempty(something(node[:local], [])) || untranslated(t, "variables of their own in DO CONCURRENT")
	ranges = ["$(target_text(t, head[:v])) in $(range_text(t, head[:start], head[:end], head[:increment]))" for head in heads]
	body = node[:body] === nothing ? [node[:assign_stmt]] : node[:body]
	in_loop(t, Node(:DoLoop, Dict{Symbol, Any}(:name => nothing, :body => body), node.id), "for $(join(ranges, ", "))")
end

"""A loop shared among threads. A sum, product, largest or smallest value is found by each thread in its own part, and then of the parts."""
function parallel_loop(t, node)
	node[:region] in (:ParallelDo, :DoParallel) || untranslated(t, "the OpenMP region $(node[:region])")
	length(node[:body]) == 1 && node[:body][1].kind == :DoLoop || untranslated(t, "an OpenMP region of more than one loop")
	loop, private, reductions = node[:body][1], Node[], Tuple{Symbol, Node}[]
	for clause in something(node[:clauses], [])
		if clause.kind == :OMPPrivate
			append!(private, clause[:vars])
		elseif clause.kind == :OMPReduction
			append!(reductions, [(clause[:operator], variable) for variable in clause[:vars]])
		elseif !(clause.kind in (:OMPShared, :OMPSchedule, :OMPNumThreads, :OMPDefault))
			untranslated(t, "the OpenMP clause $(chopprefix(string(clause.kind), "OMP"))")
		end
	end
	head = loop[:head]
	variable, range = target_text(t, head[:v]), range_text(t, head[:start], head[:end], head[:increment])
	filter!(own -> own[:v] != head[:v][:v], private)
	any(own -> is_array(t, own), private) && untranslated(t, "an array of each thread's own")
	locals = ["local $(target_text(t, own))::$(type_text(t, type_of(t, own)))" for own in private]
	isempty(reductions) && return in_loop(t, loop, "Threads.@threads for $variable in $range"; before = locals)
	symbols = Dict(:ReduceAdd => ("+", "zero"), :ReduceSub => ("+", "zero"), :ReduceMul => ("*", "one"), :ReduceMAX => ("max", "typemin"), :ReduceMIN => ("min", "typemax"))
	all(reduction -> haskey(symbols, first(reduction)) && !is_array(t, last(reduction)), reductions) || untranslated(t, "an OpenMP reduction of this kind")
	names, parts = [target_text(t, own) for (_, own) in reductions], unused(t, "parts")
	write_line(t, "# Each thread takes a part of the loop, with $(join(names, ", ")) of its own")
	write_line(t, "$parts = map(Iterators.partition($range, cld(length($range), Threads.nthreads()))) do part")
	indented(t) do
		write_line(t, "Threads.@spawn begin")
		indented(t) do
			for ((operator, own), name) in zip(reductions, names)
				write_line(t, "local $name = $(symbols[operator][2])($(type_text(t, type_of(t, own))))")
			end
			foreach(line -> write_line(t, line), locals)
			in_loop(t, loop, "for $variable in part")
			write_line(t, length(names) == 1 ? names[1] : "($(join(names, ", ")))")
		end
		write_line(t, "end")
	end
	write_line(t, "end")
	for (number, ((operator, _), name)) in enumerate(zip(reductions, names))
		symbol = symbols[operator][1]
		value = length(names) == 1 ? "fetch" : "part -> fetch(part)[$number]"
		write_line(t, symbol == "+" ? "$name += sum($value, $parts)" : symbol == "*" ? "$name *= prod($value, $parts)" : "$name = $symbol($name, $(symbol)imum($value, $parts))")
	end
end

# ---- Printing ----

"""How many values an expression prints; nothing when it is known only as the program runs."""
function value_count(t, node)
	if node.kind == :ImpliedDoLoop
		from, to, step = node[:start], node[:end], node[:increment]
		all(bound -> bound === nothing || bound.kind == :IntegerConstant, (from, to, step)) || return nothing
		inside = value_count.(Ref(t), node[:values])
		any(isnothing, inside) && return nothing
		return length(from[:n]:(step === nothing ? 1 : step[:n]):to[:n]) * sum(inside)
	end
	is_array(t, node) || return 1
	sizes = [dimension[:length] for dimension in dimensions(t, node)]
	all(size -> size !== nothing && size.kind == :IntegerConstant, sizes) || return nothing
	return prod(size -> size[:n], sizes)
end

"""The values of an implied loop, one after another."""
function spread(t, node)
	name, range = expression(t, node[:var]).text, range_text(t, node[:start], node[:end], node[:increment])
	length(node[:values]) == 1 && node[:values][1].kind != :ImpliedDoLoop && return "$(expression(t, node[:values][1]).text) for $name in $range"
	inside = (value.kind == :ImpliedDoLoop ? "($(spread(t, value)))..." : expression(t, value).text for value in node[:values])
	return "Iterators.flatten(($(join(inside, ", ")),) for $name in $range)"
end

splatted(t, node) = node.kind == :ImpliedDoLoop ? (text = spread(t, node); startswith(text, "Iterators") ? "$text..." : "($text)...") : is_array(t, node) ? "$(within(expression(t, node), ATOM))..." : expression(t, node).text
listed(t, node) = node.kind == :ImpliedDoLoop ? (text = spread(t, node); startswith(text, "Iterators") ? "join($text, \" \")" : "join(($text), \" \")") : is_array(t, node) ? "join($(expression(t, node).text), \" \")" : expression(t, node).text

"""The quoted text of a @printf with the layout of `format` for `count` values, with the `texts` that are constant in it; nothing when it has no equal."""
function printf_format(format, count, newline, texts = [])
	pieces = format_pieces(format)
	pieces === nothing && return nothing
	places = Base.count(piece -> piece isa Tuple, pieces)
	places == 0 && count !== nothing && count > 0 && return nothing
	used, text = 0, IOBuffer()
	while true
		for piece in pieces
			if piece isa Tuple
				count !== nothing && used == count && break  # a format ends at the first place without a value
				used += 1
				constant = last(piece) == "%s" ? get(texts, used, nothing) : nothing
				print(text, constant === nothing ? last(piece) : printf_text(constant))
			else
				print(text, printf_text(piece))
			end
		end
		(count === nothing || used >= count) && break
		occursin('(', replace(format, r"\"[^\"]*\"|'[^']*'" => "")) && return nothing  # it starts again at its last group
		print(text, "\\n")
	end
	return "\"" * String(take!(text)) * (newline ? "\\n" : "") * "\""
end

"""How @printf writes each of `count` values with the layout of `format`."""
function places(format, count)
	all_places = [last(piece) for piece in format_pieces(format) if piece isa Tuple]
	return isempty(all_places) ? String[] : [all_places[mod1(number, length(all_places))] for number in 1:count]
end

is_text(t, node) = node.kind == :StringConstant || (node.kind != :ImpliedDoLoop && !is_array(t, node) && something(type_of(t, node), node).kind == :String)

"""The values of a list, as println is given them: a space between them, and the texts that are constant put together."""
function joined_list(t, values)
	pieces = Any[]
	for (number, value) in enumerate(values)
		# No space between two texts, as in Fortran
		number == 1 || (is_text(t, values[number-1]) && is_text(t, value)) || push!(pieces, (" ",))
		push!(pieces, value.kind == :StringConstant ? (value[:s],) : listed(t, value))
	end
	together = Any[]
	for piece in pieces
		piece isa Tuple && !isempty(together) && last(together) isa Tuple ? (together[end] = (last(together)[1] * piece[1],)) : push!(together, piece)
	end
	return join((piece isa Tuple ? string_text(piece[1]) : piece for piece in together), ", ")
end

"""Writes the printing of the values of `node`, to `out`: nothing before the values for the screen, `stderr, ` for the other."""
function print_values(t, node, out, newline; text = false)
	node.kind == :StringFormat || (node = Node(:StringFormat, Dict{Symbol, Any}(:args => [node]), node.id))
	values, format = something(node[:args], []), node[:fmt]
	list() = joined_list(t, values)
	if format !== nothing
		format.kind == :StringConstant || untranslated(t, "a format made as the program runs")
		counts = value_count.(Ref(t), values)
		layout = strip(format[:s])
		startswith(layout, '(') && endswith(layout, ')') || untranslated(t, "the format $layout")
		texts = all(==(1), counts) ? [value.kind == :StringConstant ? value[:s] : nothing for value in values] : []
		quoted = printf_format(chop(layout; head = 1, tail = 1), any(isnothing, counts) ? nothing : sum(counts; init = 0), newline, texts)
		if quoted !== nothing
			fits = isempty(texts) ? [] : places(chop(layout; head = 1, tail = 1), length(values))
			values = [value for (number, value) in enumerate(values) if isempty(fits) || texts[number] === nothing || fits[number] != "%s"]
			call = "$(text ? "@sprintf" : "@printf")($(join([out * quoted; [splatted(t, value) for value in values]], ", ")))"
			return text ? call : write_line(t, call)
		end
		text && untranslated(t, "the format $layout")
		return write_line(t, "$(newline ? "println" : "print")($out$(list()))  # without its layout, FORMAT $(replace(layout, '\n' => ' '))")
	end
	text && return "string($(list()))"
	write_line(t, "$(newline ? "println" : "print")($(isempty(values) ? chopsuffix(out, ", ") : out)$(list()))")
end

function file_write(t, node)
	unit, values = node[:unit], something(node[:values], [])
	newline = node[:end] === nothing
	length(values) <= 1 || untranslated(t, "WRITE without a format to a file")
	value = isempty(values) ? Node(:StringFormat, Dict{Symbol, Any}(:args => []), node.id) : values[1]
	if unit !== nothing && type_of(t, unit).kind == :String
		return assign(t, unit, fixed_text(t, unit, nothing, print_values(t, value, "", false; text = true)))
	end
	unit === nothing || (unit.kind == :IntegerConstant && unit[:n] in (6, 0)) || untranslated(t, "WRITE to a file")
	print_values(t, value, unit !== nothing && unit[:n] == 0 ? "stderr, " : "", newline)
end

# ---- Jumps ----

"""Calls `visit` on `node` and on every node in it, without the values LFortran has worked out beside an expression."""
function walk(visit, node::Node)
	visit(node)
	for (field, inside) in node.fields
		field == :value && haskey(node.fields, :type) && continue
		field in (:type, :shape, :symtab, :function_signature, :iomsg) && continue
		walk(visit, inside)
	end
end
walk(visit, list::Vector) = foreach(inside -> walk(visit, inside), list)
walk(visit, other) = nothing

function jumps(body)
	count = Dict{Int, Int}()
	walk(node -> node.kind == :GoTo && (count[node[:target_id]] = get(count, node[:target_id], 0) + 1), body)
	return count
end

negated(test) = test.kind == :LogicalNot ? test[:arg] : test.kind == :IntegerCompare ? changed_node(test, :op => Dict(:Eq => :NotEq, :NotEq => :Eq, :Lt => :GtE, :GtE => :Lt, :Gt => :LtE, :LtE => :Gt)[test[:op]]) :
	Node(:LogicalNot, Dict{Symbol, Any}(:arg => test, :type => test[:type]), test.id)
changed_node(node, pairs...) = Node(node.kind, merge(node.fields, Dict{Symbol, Any}(pairs...)), node.id)
is_jump(list, target = nothing) = list isa Vector && length(list) == 1 && list[1].kind == :GoTo && (target === nothing || list[1][:target_id] == target)
same_jump(first, second) = is_jump(first) && is_jump(second, first[1][:target_id])

"""The statements of old Fortran with fewer jumps: a jump over statements becomes an `if`. `whole` is the procedure they are in."""
function without_jumps(body, whole)
	list = Node[]
	for node in body
		if node.kind == :If
			inside = without_jumps(node[:body], whole)
			rest = without_jumps(something(node[:orelse], []), whole)
			same_jump(inside, rest) ? append!(list, inside) : push!(list, changed_node(node, :body => inside, :orelse => rest))
		elseif node.kind in (:DoLoop, :WhileLoop)
			push!(list, changed_node(node, :body => without_jumps(node[:body], whole)))
		elseif node.kind == :Select
			cases = [changed_node(case, :body => without_jumps(case[:body], whole)) for case in node[:body]]
			push!(list, changed_node(node, :body => cases, :default => without_jumps(something(node[:default], []), whole)))
		else
			push!(list, node)
		end
	end
	again = true
	while again
		again = false
		for (number, node) in enumerate(list)
			next = number < length(list) ? list[number+1] : nothing
			if node.kind == :GoTo && next !== nothing && next.kind == :GoToTarget && next[:id] == node[:target_id]
				deleteat!(list, number)
				again = true
				break
			end
			node.kind == :If || continue
			if next !== nothing && next.kind == :GoToTarget && is_jump(node[:orelse], next[:id])
				list[number] = changed_node(node, :orelse => Node[])
				again = true
			elseif next !== nothing && next.kind == :GoToTarget && is_jump(node[:body], next[:id]) && !isempty(node[:orelse])
				list[number] = changed_node(node, :test => negated(node[:test]), :body => node[:orelse], :orelse => Node[])  # goes where it would go anyway
				again = true
			elseif is_jump(node[:body]) && isempty(node[:orelse])
				target = node[:body][1][:target_id]
				place = findnext(other -> other.kind == :GoToTarget && other[:id] == target, list, number + 1)
				place === nothing && continue
				skipped = list[number+1:place-1]
				labels = [other[:id] for other in skipped if other.kind == :GoToTarget]
				inside = jumps([skipped; Node[node]])
				everywhere = jumps(whole)
				any(label -> get(everywhere, label, 0) > get(inside, label, 0), labels) && continue
				kept = filter(other -> other.kind != :GoToTarget || get(jumps(skipped), other[:id], 0) > 0, skipped)
				isempty(kept) || (list[number] = changed_node(node, :test => negated(node[:test]), :body => kept))
				splice!(list, (isempty(kept) ? number : number + 1):place-1)
				again = true
			end
			again && break
		end
	end
	return list
end

"""The statements with a jump to the end of the loop it is in as `continue`, and one to what follows the loop as `break`."""
function with_turns(body, loop_end = nothing, loop_after = nothing)
	return map(enumerate(body)) do (number, node)
		if node.kind == :GoTo && node[:target_id] == loop_end
			return Node(:Cycle, Dict{Symbol, Any}(), node.id)
		elseif node.kind == :GoTo && node[:target_id] == loop_after
			return Node(:Exit, Dict{Symbol, Any}(), node.id)
		elseif node.kind in (:DoLoop, :WhileLoop)
			inside = node[:body]
			after = number < length(body) && body[number+1].kind == :GoToTarget ? body[number+1][:id] : nothing
			ending = !isempty(inside) && last(inside).kind == :GoToTarget ? last(inside)[:id] : nothing
			return changed_node(node, :body => with_turns(inside, ending, after))
		end
		lists = [field => with_turns(node[field], loop_end, loop_after) for field in (:body, :orelse, :default) if node[field] isa Vector && node.kind != :OMPRegion]
		return isempty(lists) ? node : changed_node(node, lists...)
	end
end

"""The statements without the labels nothing goes to."""
function without_labels(body, used)
	kept = filter(node -> node.kind != :GoToTarget || get(used, node[:id], 0) > 0, body)
	return map(kept) do node
		lists = [field => without_labels(node[field], used) for field in (:body, :orelse, :default) if node[field] isa Vector]
		isempty(lists) ? node : changed_node(node, lists...)
	end
end

# ---- What each procedure changes, and what each part of the program needs ----

"""The variable a target is in: of `a(i)` and `p%x`, `a` and `p`."""
base(node) = node.kind == :Var ? node : node.kind in (:ArrayItem, :ArraySection, :StructInstanceMember, :StringSection, :StringItem) ? base(something(node[:v], node[:arg])) : node.kind == :ArrayPhysicalCast ? base(node[:arg]) : nothing

"""Whether an argument is changed in place in Julia, as an array or a structure is."""
in_place(t, node) = (type = type_of(t, node); type === nothing || type.kind in (:Array, :StructType))

"""The names a statement gives a value to, without going into the statements in it."""
function given_values(t, node)
	kind = node.kind
	targets = kind == :Assignment ? [node[:target]] : kind == :IntrinsicImpureSubroutine && !(node[:sub_intrinsic_id] in (1, 2)) ? node[:args] : kind == :DoLoop ? [node[:head][:v]] :
		kind == :Allocate ? [argument[:a] for argument in node[:args]] : kind in (:ExplicitDeallocate, :ImplicitDeallocate) ? node[:vars] : kind == :FileWrite && node[:unit] !== nothing ? [node[:unit]] : kind == :FileRead ? something(node[:values], []) : []
	if kind in (:SubroutineCall, :FunctionCall)
		called = last(meaning(t, node[:name]))
		called.kind == :Function && (targets = [argument[:value] for (wanted, argument) in zip(called[:args], node[:args]) if argument[:value] !== nothing && wanted[:v].text in changed_by(t, called)])
	end
	bases = (base(target) for target in targets if target isa Node)
	return Name[variable[:v] for variable in bases if variable !== nothing]
end

"""Every procedure of the program."""
all_procedures(t) = [owner for owner in values(t.owners) if owner.kind == :Function]

function find_changes(t)
	bodies = [owner for owner in values(t.owners) if owner.kind in (:Function, :Program)]
	changed, before = Set{Name}(), -1
	while length(changed) != before
		before = length(changed)
		for owner in bodies
			walk(node -> union!(changed, given_values(t, node)), something(owner[:body], []))
		end
		for procedure in all_procedures(t)
			table = procedure[:symtab][:id]
			t.changed[procedure.id] = Set(argument[:v].text for argument in procedure[:args] if argument[:v] in changed)
		end
	end
end

function register(t, node, parent)
	symbols = node[:symtab]
	symbols === nothing && return
	t.tables[symbols[:id]] = Dict(symbols[:symbols])
	t.owners[symbols[:id]] = node
	t.parents[symbols[:id]] = parent
	foreach(pair -> last(pair).fields |> fields -> haskey(fields, :symtab) && register(t, last(pair), symbols[:id]), symbols[:symbols])
end

provided(name) = name == "omp_lib" || startswith(name, "lfortran_intrinsic") || startswith(name, "iso_")

"""A name no part of the program has."""
unused(t, name) = any(table -> haskey(table, name), values(t.tables)) ? name * "_" : name

"""The names `list` mentions."""
function mentioned(list)
	names = Set{Name}()
	walk(node -> node.kind == :Var && push!(names, node[:v]), list)
	return names
end

is_variable(node) = node.kind == :Variable
needed_for(node) = Any[node[:symbolic_value]; plain_type(node[:type]).kind == :Array ? [bound for dimension in plain_type(node[:type])[:dims] for bound in (dimension[:start], dimension[:length])] : []; element(plain_type(node[:type]))[:len]]

"""Variables in the order in which each needs those before it."""
function in_order(t, names, table)
	ordered = String[]
	function add(name)
		name in ordered && return
		foreach(needed -> needed.table == table && needed.text in names && needed.text != name && add(needed.text), mentioned(filter(!isnothing, needed_for(t.tables[table][name]))))
		push!(ordered, name)
	end
	foreach(add, sort!(collect(names)))
	return ordered
end

# ---- Procedures ----

"""The variables whose value is read outside the loops that go over them."""
function outside_loops(node::Node, name)
	node.kind == :Var && return node[:v] == name
	head = node[:head]
	heads = head isa Vector ? head : head isa Node ? [head] : node.kind == :ImpliedDoLoop ? [node[:var] === nothing ? node : Node(:do_loop_head, Dict{Symbol, Any}(:v => node[:var]), 0)] : []
	any(one -> one isa Node && one[:v] isa Node && one[:v].kind == :Var && one[:v][:v] == name, heads) && return any(bound -> bound !== nothing && outside_loops(bound, name), [one[bound] for one in heads for bound in (:start, :end)])
	node.kind == :OMPRegion && return outside_loops(node[:body], name)
	return any(((field, inside),) -> !(field == :value && haskey(node.fields, :type)) && !(field in (:type, :shape, :symtab, :iomsg)) && outside_loops(inside, name), node.fields)
end
outside_loops(list::Vector, name) = any(inside -> outside_loops(inside, name), list)
outside_loops(other, name) = false

"""
What a list of statements does first with the variable `name`: `:read`, when it may read it, `:given`, when it gives it a
value whatever happens, or `:nothing`.
"""
function first_use(t, list, name)
	for node in list
		use = first_use_of(t, node, name)
		use == :nothing || return use
	end
	return :nothing
end

function first_use_of(t, node, name)
	reads(part) = part !== nothing && name in mentioned(part isa Vector ? part : [part])
	kind = node.kind
	if kind == :Assignment && node[:target].kind == :Var && node[:target][:v] == name
		return reads(node[:value]) ? :read : :given
	elseif kind == :If || kind == :Select
		reads(node[:test]) && return :read
		branches = kind == :If ? [node[:body], something(node[:orelse], [])] : [[case[:body] for case in node[:body]]; [something(node[:default], [])]]
		uses = [first_use(t, branch, name) for branch in branches]
		return :read in uses ? :read : all(==(:given), uses) ? :given : :nothing
	elseif kind == :DoLoop
		reads([node[:head][:start], node[:head][:end], something(node[:head][:increment], node[:head][:end])]) && return :read
		node[:head][:v].kind == :Var && node[:head][:v][:v] == name && return :given
		return first_use(t, node[:body], name) == :read ? :read : :nothing
	elseif kind == :WhileLoop
		return reads(node[:test]) || first_use(t, node[:body], name) == :read ? :read : :nothing
	end
	return outside_loops(node, name) ? :read : :nothing
end

"""The loops whose variable the program may read after them, by number: with a jump in it, all those whose variable is read anywhere outside its loops."""
function loops_read_after(t, body, others)
	found = Set{Int}()
	jumping = !isempty(jumps(body))
	implied(node) = node.kind in (:Print, :FileWrite) ? (names = Name[]; walk(one -> one.kind == :ImpliedDoLoop && push!(names, one[:var][:v]), node); names) : Name[]
	function visit(list, following)  # following: the statements that may come after the list, in order, in groups
		for (number, node) in enumerate(list)
			rest = [list[number+1:end], following...]
			names = node.kind == :DoLoop && node[:head][:v].kind == :Var ? [node[:head][:v][:v]] : implied(node)
			for name in names
				if jumping || outside_loops(others, name)
					outside_loops(Any[body, others], name) && push!(found, node.id)
					continue
				end
				use = :nothing
				for group in rest
					use = first_use(t, group, name)
					use == :nothing || break
				end
				use == :read && push!(found, node.id)
			end
			if node.kind in (:DoLoop, :WhileLoop)
				again = node.kind == :WhileLoop ? Node[Node(:Again, Dict{Symbol, Any}(:test => node[:test]), 0)] : Node[]
				visit(node[:body], [again, node[:body], rest...])
			elseif node.kind == :If
				visit(node[:body], rest)
				visit(something(node[:orelse], []), rest)
			elseif node.kind == :Select
				foreach(case -> visit(case[:body], rest), node[:body])
				visit(something(node[:default], []), rest)
			end
		end
	end
	visit(body, [])
	return found
end

"""The variables that each thread of a parallel loop has its own of, and that nothing outside the loop mentions."""
function only_private(body, table)
	regions = filter(node -> node.kind == :OMPRegion, body)
	private = [variable[:v] for region in regions for clause in something(region[:clauses], []) if clause.kind == :OMPPrivate for variable in clause[:vars]]
	outside = mentioned(filter(node -> node.kind != :OMPRegion, body))
	return [name.text for name in private if name.table == table && !(name in outside)]
end

function loop_names(list)
	names = Set{Name}()
	walk(list) do node
		heads = node[:head] isa Vector ? node[:head] : node[:head] isa Node ? [node[:head]] : []
		foreach(head -> push!(names, head[:v][:v]), heads)
		node.kind == :ImpliedDoLoop && push!(names, node[:var][:v])
	end
	return names
end

function return_text(t)
	gives = [name_text(t, Name(t.procedure.table, name)) for name in t.procedure.gives]
	isempty(gives) && return t.procedure.program ? "return" : "return nothing"
	return "return " * join(gives, ", ")
end

"""Whether a procedure gives back its argument `name` without reading what it was: one said to be so, or one of old Fortran given a value before anything else."""
function only_given_back(t, procedure, name)
	variable = t.tables[procedure[:symtab][:id]][name]
	variable[:intent] == :Out && return true
	return variable[:intent] == :Unspecified && first_given(t, something(procedure[:body], []), Name(procedure[:symtab][:id], name), variable) != 0
end

"""Whether the first mention of the variable `name` in `body` gives it its value, so that it needs no line of its own: the number of that statement, or 0."""
function first_given(t, body, name::Name, variable)
	index = findfirst(node -> name in mentioned([node]), body)
	index === nothing && return 0
	node, type = body[index], plain_type(variable[:type])
	if type.kind == :Array
		node.kind == :Allocate && variable[:type].kind == :Allocatable && return node.id
		node.kind == :Assignment && node[:target].kind == :Var && node[:target][:v] == name && !(name in mentioned([node[:value]])) || return 0
		variable[:type].kind == :Allocatable && return is_array(t, node[:value]) ? node.id : 0
		all(dimension -> dimension[:start] === nothing || is_one(dimension[:start]), type[:dims]) || return 0
		return is_array(t, node[:value]) && !is_convertible(node[:value]) ? node.id : 0
	end
	node.kind == :Assignment && node[:target].kind == :Var && node[:target][:v] == name && !(name in mentioned([node[:value]])) && return node.id
	node.kind == :IntrinsicImpureSubroutine && node[:sub_intrinsic_id] in (0, 7, 9) && return node.id
	return 0
end

initial_text(t, variable) = plain_type(variable[:type]).kind == :String ? string_text(rpad(variable[:value][:s], something(element(plain_type(variable[:type]))[:len][:n], 0))) : expression(t, variable[:symbolic_value]).text

"""An array with nothing in it, of the type and dimensions of an allocatable one."""
empty_array(t, type, variable) = length(type[:dims]) == 1 ? "$(type_text(t, type, variable))[]" : "Array{$(type_text(t, type, variable))}(undef, $(join(fill("0", length(type[:dims])), ", ")))"

function write_procedure(t, node)
	before, table, program = t.procedure, node[:symtab][:id], node.kind == :Program
	t.here = node.id
	symbols = t.tables[table]
	arguments = program ? String[] : [argument[:v].text for argument in node[:args]]
	outs = [name for name in arguments if name in changed_by(t, node) && !in_place(t, Node(:Var, Dict{Symbol, Any}(:v => Name(table, name)), 0))]
	result = !program && node[:return_var] !== nothing ? node[:return_var][:v].text : nothing
	result !== nothing && !isempty(outs) && untranslated(t, "the function $(node[:name]), which also changes its argument $(first(outs))")
	optional(name) = symbols[name][:presence] == :Optional
	any(optional, outs) && untranslated(t, "the optional argument $(first(filter(optional, outs))) of $(node[:name]), which gives a value back")
	foreach(name -> last(meaning(t, Name(table, name))).kind == :Variable && symbols[name][:type].kind == :StructType && name in changed_by(t, node) && any_whole_change(node, Name(table, name)) && untranslated(t, "a change of the whole structure $name"), arguments)
	body = collect(Node, something(node[:body], []))
	while true
		simpler = without_jumps(body, body)
		simpler = without_labels(simpler, jumps(simpler))
		length(simpler) == length(body) && jumps(simpler) == jumps(body) && (body = simpler; break)
		body = simpler
	end
	body = with_turns(body)
	body = without_labels(body, jumps(body))
	while !isempty(body) && (last(body).kind == :Return || (program && last(body).kind == :Stop && last(body)[:code] === nothing))
		pop!(body)
	end
	inner = [symbol for (_, symbol) in sort!(collect(symbols); by = first) if symbol.kind == :Function && symbol[:function_signature][:deftype] == :Implementation]
	nested = any(procedure -> any(name -> name.table == table && symbols[name.text].kind == :Variable, mentioned([procedure[:body]; [declared for (_, symbol) in t.tables[procedure[:symtab][:id]] if symbol.kind == :Variable for declared in needed_for(symbol) if declared isa Node]])), inner)
	nested || foreach(procedure -> (write_procedure(t, procedure); write_line(t)), inner)

	names = mentioned([body; nested ? [procedure[:body] for procedure in inner] : []])
	result === nothing || push!(names, Name(table, result))
	while true  # with what their sizes and first values mention
		more = union(names, (mentioned(filter(!isnothing, needed_for(symbols[name.text]))) for name in names if name.table == table && symbols[name.text].kind == :Variable)...)
		length(more) == length(names) && break
		names = more
	end
	own = [name.text for name in names if name.table == table && symbols[name.text].kind == :Variable && !haskey(t.shared, (table, name.text)) && !startswith(name.text, "lfortran_iomsg") && !contains(name.text, "~fpcast") && (!(name.text in arguments) || (name.text in outs && only_given_back(t, node, name.text)))]
	loops = loop_names(body)
	everything = [body; nested ? [procedure[:body] for procedure in inner] : []; result === nothing ? [] : [node[:return_var]]]
	only_loops = [name for name in own if Name(table, name) in loops && !outside_loops(everything, Name(table, name))]
	setdiff!(own, only_loops)
	setdiff!(own, only_private(body, table))
	after = loops_read_after(t, body, [procedure[:body] for procedure in (nested ? inner : [])])
	first_at = Dict(name => first_given(t, body, Name(table, name), symbols[name]) for name in own if symbols[name][:storage] != :Parameter)
	filter!(pair -> last(pair) != 0, first_at)
	t.procedure = Procedure(node, table, result === nothing ? outs : [result], program, first_at, after, Union{String, Nothing}[])

	# A function that only gives one value back needs no variable for it
	single = result !== nothing && !isempty(body) && last(body).kind == :Assignment && last(body)[:target].kind == :Var && last(body)[:target][:v] == Name(table, result) &&
		count(name -> name == Name(table, result), all_mentions(body)) == 1 && !nested && !is_array(t, last(body)[:target]) && !(plain_type(symbols[result][:type]).kind in (:String, :StructType))
	single && setdiff!(own, [result])

	given = [name_text(t, Name(table, name)) for name in arguments if !(name in outs && only_given_back(t, node, name))]
	required = something(findlast(name -> !optional(name), arguments), 0)
	for (number, name) in enumerate(arguments)
		number > required && (given = [text == name_text(t, Name(table, name)) ? "$text = nothing" : text for text in given])
	end
	write_line(t, "function $(program ? "main" : procedure_name(t, node))($(join(given, ", ")))")
	indented(t) do
		changed = Set{Name}()
		walk(one -> union!(changed, given_values(t, one)), body)
		global_names = sort!(unique([name_text(t, first(meaning(t, name))) for name in changed if is_global(t, name) && !(is_array_name(t, name) && last(meaning(t, name))[:type].kind != :Allocatable)]))
		isempty(global_names) || write_line(t, "global $(join(global_names, ", "))")
		declare(t, own, symbols, table, first_at)
		nested && foreach(procedure -> (write_procedure(t, procedure); write_line(t)), inner)
		if single
			statements(t, body[1:end-1])
			t.here = last(body).id
			write_line(t, "return " * expression(t, last(body)[:value]).text)
		else
			statements(t, body)
			program || !isempty(body) && last(body).kind in (:Stop, :ErrorStop) || write_line(t, return_text(t))
		end
	end
	write_line(t, "end")
	t.procedure = before
end

any_whole_change(node, name) = (found = false; walk(one -> one.kind == :Assignment && one[:target].kind == :Var && one[:target][:v] == name && (found = true), node[:body]); found)
all_mentions(list) = (names = Name[]; walk(node -> node.kind == :Var && push!(names, node[:v]), list); names)
is_array_name(t, name) = (type = type_of_name(t, name); type !== nothing && type.kind == :Array)

"""Whether a variable is of the module being written, or shared by procedures, which Julia is told of before it gives it a value."""
function is_global(t, name)
	name, node = meaning(t, name)
	node.kind == :Variable || return false
	haskey(t.shared, (name.table, name.text)) && return true
	owner = t.owners[name.table]
	return owner.kind == :Module && owner[:name] == t.mod
end

"""Writes the constants and variables of a procedure that need a line of their own."""
function declare(t, own, symbols, table, first_at)
	plain = Dict{String, Vector{String}}()
	kinds = String[]
	for name in in_order(t, Set(own), table)
		variable, text = symbols[name], name_text(t, Name(table, name))
		type = plain_type(variable[:type])
		if variable[:storage] == :Parameter
			write_line(t, "$text = $(initial_text(t, variable))")
		elseif haskey(first_at, name)
			continue
		elseif type.kind == :Array
			if variable[:symbolic_value] !== nothing
				write_line(t, "$text = $(own_initial(t, variable))")
			elseif variable[:type].kind == :Allocatable
				write_line(t, "$text = $(empty_array(t, type, variable))")
			else
				write_line(t, "$text = $(new_array(t, variable, type[:dims]))")
			end
		elseif type.kind == :StructType
			write_line(t, "$text = $(type_text(t, type, variable))()")
		elseif type.kind == :FunctionType
			untranslated(t, "the procedure pointer $name")
		elseif variable[:symbolic_value] !== nothing
			write_line(t, "$text::$(type_text(t, type, variable)) = $(initial_text(t, variable))")
		else
			julia = type_text(t, type, variable)
			julia in kinds || push!(kinds, julia)
			push!(get!(plain, julia, String[]), text)
		end
	end
	foreach(kind -> write_line(t, "local $(join((name * "::" * kind for name in plain[kind]), ", "))"), kinds)
end

"""The first values of an array, those of a single one repeated."""
function own_initial(t, variable)
	value = variable[:symbolic_value]
	value.kind == :ArrayBroadcast || is_array(t, value) || return "fill($(expression(t, value).text), $(join((expression(t, size[:length]).text for size in plain_type(variable[:type])[:dims]), ", ")))"
	value.kind == :ArrayBroadcast && return "fill($(expression(t, value[:array]).text), $(join((expression(t, size[:length]).text for size in plain_type(variable[:type])[:dims]), ", ")))"
	given, wanted = plain_type(value[:type])[:dims], plain_type(variable[:type])[:dims]
	return length(given) == length(wanted) ? own(t, value) : "reshape($(own(t, value)), $(join((expression(t, size[:length]).text for size in wanted), ", ")))"
end

"""Writes a variable of a module, or shared by procedures, with the value it starts with."""
function write_global(t, variable, text)
	type = plain_type(variable[:type])
	if type.kind == :Array
		value = variable[:symbolic_value] !== nothing ? own_initial(t, variable) : variable[:type].kind == :Allocatable ? empty_array(t, type, variable) : new_array(t, variable, type[:dims])
		return write_line(t, "$(variable[:type].kind == :Allocatable ? "" : "const ")$text = $value")
	end
	zero = Dict(:Logical => "false", :String => "\"\"", :StructType => "")
	value = variable[:symbolic_value] !== nothing ? initial_text(t, variable) : type.kind == :StructType ? "$(type_text(t, type, variable))()" : get(zero, type.kind, "0")
	write_line(t, "$text::$(type_text(t, type, variable)) = $value")
end

function write_structure(t, node)
	node[:parent] === nothing || untranslated(t, "the type $(node[:name]), which extends another")
	write_line(t, "Base.@kwdef mutable struct $(safe(t, node[:name]))")
	indented(t) do
		table = node[:symtab][:id]
		for member in node[:members]
			variable = t.tables[table][member]
			type = plain_type(variable[:type])
			if type.kind == :Array
				value = variable[:symbolic_value] !== nothing ? own_initial(t, variable) : variable[:type].kind == :Allocatable ? empty_array(t, type, variable) : new_array(t, variable, type[:dims])
				write_line(t, "$member::Array{$(type_text(t, type, variable)), $(length(type[:dims]))} = $value")
			else
				write_global(t, variable, member)
			end
		end
	end
	write_line(t, "end")
end

# ---- The program ----

"""Gives the variables that keep their value between calls, and those of COMMON blocks, names of their own outside the procedures."""
function share_variables(t)
	shared, blocks = Tuple{Int, Node, String}[], Dict{String, Vector{Pair{String, Node}}}()
	for table in sort!(collect(keys(t.tables)))
		owner = t.owners[table]
		owner.kind in (:Function, :Program) || continue
		for (name, symbol) in sort!(collect(t.tables[table]); by = first)
			if symbol.kind == :Variable && symbol[:storage] == :Save && owner.kind == :Function && symbol[:common_block] === nothing
				text = unused(t, "$(owner[:name])_$name")
				t.shared[(table, name)] = text
				push!(shared, (table, symbol, text))
			elseif symbol.kind == :CommonBlock
				block, members = isempty(symbol[:block_name]) ? "common" : symbol[:block_name], symbol[:members]
				known = get!(() -> (new = [unused(t, "$(block)_$(member.text)") => t.tables[table][member.text] for member in members]; foreach(pair -> push!(shared, (0, last(pair), first(pair))), new); new), blocks, block)
				for (number, member) in enumerate(members)
					variable = t.tables[table][member.text]
					number <= length(known) && same_shape(variable, last(known[number])) || (t.here = owner.id; untranslated(t, "the COMMON block $block, which is not the same in every procedure"))
					t.shared[(table, member.text)] = first(known[number])
				end
			end
		end
	end
	return shared
end

function same_shape(one, other)
	first_type, second_type = plain_type(one[:type]), plain_type(other[:type])
	sizes(type) = type.kind == :Array ? [size[:length] === nothing ? nothing : size[:length][:n] for size in type[:dims]] : []
	return element(first_type).kind == element(second_type).kind && element(first_type)[:kind] == element(second_type)[:kind] && sizes(first_type) == sizes(second_type)
end

"""Writes `write` apart, then the lines `using` it needs, then what it wrote."""
function with_uses(write, t)
	lines, uses = t.lines, t.uses
	t.lines, t.uses = String[], Set{String}()
	write()
	written, needed = t.lines, t.uses
	t.lines, t.uses = lines, uses
	text = join(written, '\n')
	names = Dict{String, Vector{String}}()
	for line in needed
		place, name = split(line, ": ")
		push!(get!(names, place, String[]), name)
	end
	for (name, place) in NEED_MODULE
		occursin(Regex("(?<![\\w.])\\Q$name\\E\\("), text) && push!(get!(names, "using $place", String[]), name)
	end
	occursin(r"@s?printf\(", text) && (names["using Printf"] = [])
	isempty(names) || foreach(place -> write_line(t, isempty(names[place]) ? place : "$place: $(join(sort(names[place]), ", "))"), sort!(collect(keys(names)); by = place -> (contains(place, " ."), place)))
	isempty(names) || write_line(t)
	append!(t.lines, written)
end

function write_module(t, node, shared, wanted)
	t.mod, table = node[:name], node[:symtab][:id]
	symbols = t.tables[table]
	write_line(t, "module $(safe(t, node[:name]))")
	write_line(t)
	with_uses(t) do
		start = length(t.lines)
		constants = Set(name for (name, symbol) in symbols if symbol.kind == :Variable && symbol[:storage] == :Parameter && Name(table, name) in wanted)
		foreach(name -> write_line(t, "const $(safe(t, name)) = $(symbols[name][:symbolic_value] |> value -> is_array(t, value) ? own(t, value) : initial_text(t, symbols[name]))"), in_order(t, constants, table))
		foreach(name -> write_structure(t, symbols[name]), sort!([name for (name, symbol) in symbols if symbol.kind == :Struct]))
		variables = Set(name for (name, symbol) in symbols if symbol.kind == :Variable && symbol[:storage] != :Parameter)
		foreach(name -> write_global(t, symbols[name], safe(t, name)), in_order(t, variables, table))
		foreach(((place, variable, text),) -> place != 0 && within_table(t, place, table) && write_global(t, variable, text), shared)
		length(t.lines) > start && write_line(t)
		for (_, symbol) in sort!(collect(symbols); by = first)
			symbol.kind == :Function && symbol[:function_signature][:deftype] == :Implementation || continue
			write_procedure(t, symbol)
			write_line(t)
		end
	end
	write_line(t, "end")
	write_line(t)
	t.mod = nothing
end

within_table(t, table, outer) = table == outer || (table != 0 && haskey(t.parents, table) && t.parents[table] != table && within_table(t, t.parents[table], outer))

const EMITTED = union(Set(values(ELEMENTAL)), Set(["all", "any", "argmax", "argmin", "ceil", "circshift", "cld", "collect", "complex", "copy", "count", "deepcopy", "dot", "dropdims", "eps", "exit", "fetch", "fill", "first", "floatmax", "floatmin", "floor", "ifelse", "isempty", "isodd", "join", "length",
	"map", "maximum", "minimum", "norm", "print", "println", "prod", "rand", "rand!", "real", "repeat", "reshape", "round", "rpad", "size", "string", "sum", "time", "transpose", "trunc", "typemax", "typemin", "vec", "zero", "one", "zeros", "stderr"]))

function write_program(root, reserved)
	t = Translation(Dict(), Dict(), Dict(), Dict(), Dict(), union(KEYWORDS, reserved), Set(), nothing, nothing, String[], 0, 0)
	register(t, root, 0)
	find_changes(t)
	shared = share_variables(t)
	wanted = Set{Name}()
	for table in values(t.owners)
		union!(wanted, first(meaning(t, name)) for name in mentioned(Any[something(table[:body], [])]) if t.tables[name.table][name.text].kind in (:Variable, :ExternalSymbol))
	end
	for symbols in values(t.tables), symbol in values(symbols)
		symbol.kind == :Variable && union!(wanted, first(meaning(t, name)) for name in mentioned(filter(!isnothing, needed_for(symbol))))
	end
	units = root[:symtab][:symbols]
	modules = Dict(name => unit for (name, unit) in units if unit.kind == :Module && !provided(name))
	written = Set{String}()
	function write_after_needed(name)
		name in written && return
		push!(written, name)
		foreach(needed -> haskey(modules, needed) && write_after_needed(needed), something(modules[name][:dependencies], []))
		write_module(t, modules[name], shared, wanted)
	end
	foreach(write_after_needed, sort!(collect(keys(modules))))
	with_uses(t) do
		start = length(t.lines)
		inside(place) = any(unit -> within_table(t, place, unit[:symtab][:id]), values(modules))
		foreach(((place, variable, text),) -> (place == 0 || !inside(place)) && write_global(t, variable, text), shared)
		length(t.lines) > start && write_line(t)
		for (_, unit) in units
			unit.kind == :Function && unit[:function_signature][:deftype] == :Implementation && (write_procedure(t, unit); write_line(t))
		end
		for (_, unit) in units
			unit.kind == :Program && (write_procedure(t, unit); write_line(t); write_line(t, "main()"))
		end
	end
	return join(t.lines, '\n') * "\n"
end

"""The Fortran program `file` in Julia; `command(options...)` is the command that starts LFortran on it with those options."""
function translate_fortran(file, command)
	said, folder = IOBuffer(), mktempdir()
	read_with(options...) = (out = IOBuffer(); success(pipeline(Cmd(command("--no-color", "--openmp", "--show-asr", options...); dir = folder); stdout = out, stderr = said)) ? String(take!(out)) : throw(Untranslated(String(strip(first(split(String(take!(said)), "\n\nNote: Please report")))), 0)))
	root = read_representation(read_with("--clojure"))
	try
		text = write_program(root, Set{String}())
		used = Set(found[1] for found in eachmatch(r"(?<![\w.@])([a-z]\w*!?)\.?(?=\()", text))
		text = write_program(root, intersect(used, EMITTED))
		return "# $(basename(file)), translated from Fortran\n\n" * text
	catch stop
		stop isa Untranslated && !(stop.line in (nothing, 0)) && throw(Untranslated(stop.what, line_of(read_with("--json"), stop.line)))
		rethrow()
	end
end

end
