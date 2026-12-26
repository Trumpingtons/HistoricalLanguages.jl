module printing
    implicit none
contains
    subroutine show(k, v)
        integer, intent(in) :: k
        real, intent(in) :: v
        write (*, "('in a module: ', i2, 1x, f6.3)") k, v
    end subroutine show
end module printing
program pr
    use printing
    implicit none
    real(8) :: x
    integer :: i
    integer :: k(3) = [1, 20, 300]
    character(5) :: name
    x = 1234.5678d0
    name = 'Ada'
    write (*, *) 'list', 7
    write (unit=*, fmt=10) x, x  ! a comment with write (*, *) in it
10  format (f10.2, 2x, es12.4)
    write (6, '(a, i4.3, "%", 3(1x, i2))') "it's ", 7, 1, 2, 3
    print '(i5)', 1, 2, 3
    print '(3i5)', k
    print '(a5, a, a2)', 'ab', '|', 'xyz'
    print '(a, a)', name, '|'
    write (*, '(1pe12.3, /, i0, " done")') x, 42
    if (x > 1) write (*, '(a, &
        & i3)') 'continued', 5
    write (*, '(a, i3, a, i3)') 'stops early', 5
    do i = 1, 2
        write (*, 20) i, 'say "hi" $x \n'
    end do
20  format ('i = ', i2, ', ', a)
    write (*, '(a)')
    call show(3, 2.5)
    write (*, '(a, f0.1)') 'a price: $', 2.5
    print '(2(i2, 1x), a)', 1, i, 'group'
end program pr
