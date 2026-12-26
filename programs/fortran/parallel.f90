! The area under 4 / (1 + x^2) from 0 to 1, which is pi, as the sum of thin rectangles split among threads:
! each thread adds its own, and OpenMP adds the parts at the end
program parallel
    use omp_lib
    implicit none
    integer, parameter :: dp = kind(1.0d0)
    integer, parameter :: rectangles = 200000000
    real(dp) :: total, x, start
    integer :: i

    start = omp_get_wtime()
    total = 0
    !$omp parallel do private(x) reduction(+:total)
    do i = 1, rectangles
        x = (i - 0.5_dp) / rectangles
        total = total + 4 / (1 + x * x)
    end do
    !$omp end parallel do
    print *, "pi =", total / rectangles
    print *, "on", omp_get_max_threads(), "threads, in", omp_get_wtime() - start, "seconds"
end program parallel
