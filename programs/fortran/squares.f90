! A function and a program that calls it: short enough to follow from Fortran to machine code
module sums
    implicit none
contains
    integer function squares(n) result(total)
        integer, intent(in) :: n
        integer :: i
        total = 0
        do i = 1, n
            total = total + i * i
        end do
    end function squares
end module sums

program main
    use sums
    implicit none
    print *, "The sum of the first 10 squares is", squares(10)
end program main
