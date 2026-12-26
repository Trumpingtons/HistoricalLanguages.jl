program escape_time
    implicit none
    integer, parameter :: dp = kind(1.0d0), long = selected_int_kind(18)
    integer(long) :: start, finish, rate, total
    integer :: run
    do run = 1, 12
        call system_clock(start, rate)
        total = escape(500)
        call system_clock(finish)
        print *, 1000.0_dp * real(finish - start, dp) / real(rate, dp), total
    end do
contains
    integer(long) function escape(n) result(total)
        integer, intent(in) :: n
        integer :: i, j, k
        real(dp) :: x, y, cx, cy, t
        total = 0
        do j = 1, n
            cy = -1.5_dp + 3.0_dp * (j - 1) / (n - 1)
            do i = 1, n
                cx = -2.0_dp + 3.0_dp * (i - 1) / (n - 1)
                x = 0
                y = 0
                do k = 1, 200
                    t = x * x - y * y + cx
                    y = 2 * x * y + cy
                    x = t
                    if (x * x + y * y > 4) exit
                    total = total + 1
                end do
            end do
        end do
    end function escape
end program escape_time
