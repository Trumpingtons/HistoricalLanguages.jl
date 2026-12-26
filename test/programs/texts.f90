program strings
    implicit none
    character(12) :: word, other
    character(3) :: code
    character(20) :: line
    integer :: i, n, vowels
    integer, allocatable :: list(:), table(:, :)
    logical :: found
    word = 'fortran'
    other = 'FORTRAN IV'
    vowels = 0
    do i = 1, len_trim(word)
        select case (word(i:i))
        case ('a', 'e', 'i', 'o', 'u')
            vowels = vowels + 1
        end select
    end do
    print *, vowels, len(word), len_trim(other), index(other, 'IV')
    code = other
    print '(3a)', '[', code, ']'
    write (line, '(a, i3.3)') 'file', 7
    print '(a)', trim(line)
    if (word == 'fortran') print *, 'equal'
    if (other < word) print *, 'before'
    n = 0
    found = .false.
    do while (.not. found)
        n = n + 1
        found = n * n > 200
    end do
    print *, n
    allocate(list(n), table(2, 3))
    list = [(i * i, i = 1, n)]
    table = 0
    table(2, :) = list(1:3)
    print *, sum(list), maxloc(list), table, count(list > 50), size(table, 1)
    print *, sum(list, mask=list > 100), product(table(2, :)), all(list > 0), minval(table, dim=1)
    print *, iand(12, 10), ior(12, 10), ishft(1, 4), int(3.99), nint(2.5), nint(-2.5), modulo(-7, 3), mod(-7, 3), abs(-3)
    print *, 7 / 2, -7 / 2, 2**10, 2.5d0**2, real(1, 8) / 3, ceiling(-1.5), floor(-1.5)
    word(1:1) = 'F'
    print *, word
end program strings
