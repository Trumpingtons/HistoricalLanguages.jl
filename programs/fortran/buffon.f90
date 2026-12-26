! Buffon's needle: an estimate of pi from random throws of a needle on ruled paper
program buffon
    implicit none
    integer, parameter :: dp = kind(1.0d0)
    integer, parameter :: throws = 3000000
    real(dp), parameter :: needle = 20.0_dp, height = 200.0_dp
    real(dp) :: u(3), dx, dy, rsq, y1, y2, low, high, start, finish
    integer :: i, hits, n

    hits = 0
    n = 0
    call random_seed()  ! other throws each time the program runs
    call cpu_time(start)
    do i = 1, throws
        call random_number(u)
        dx = 2 * u(1) - 1
        dy = 2 * u(2) - 1
        rsq = dx**2 + dy**2
        if (rsq > 0 .and. rsq < 1) then
            y1 = height * u(3)
            y2 = y1 + needle * dy / sqrt(rsq)
            low = min(y1, y2)
            high = max(y1, y2)
            if (ceiling(low / needle) == floor(high / needle)) hits = hits + 1
            n = n + 1
        end if
    end do
    call cpu_time(finish)
    print *, "hits =", hits, " n =", n
    print *, "Buffon: estimated pi =", 2.0_dp * n / hits, " took", finish - start, "seconds"
end program buffon
