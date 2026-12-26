! Linear systems A z = x solved by the conjugate gradient, without and with a Jacobi preconditioner
module solver
    implicit none
    integer, parameter :: dp = kind(1.0d0)
contains
    subroutine conjugate_gradient(a, x, d, z, steps)
        real(dp), intent(in) :: a(:, :), x(:), d(:)
        real(dp), intent(out) :: z(:)
        integer, intent(out) :: steps
        real(dp) :: r(size(x)), y(size(x)), p(size(x)), q(size(x)), rho, rho0, alpha, goal
        goal = 1.0e-10_dp * sqrt(dot_product(x, x))
        z = 0
        r = x
        y = d * r
        p = y
        rho = dot_product(r, y)
        steps = 0
        do while (sqrt(dot_product(r, r)) > goal .and. steps < 2000)
            q = matmul(a, p)
            alpha = rho / dot_product(p, q)
            z = z + alpha * p
            r = r - alpha * q
            y = d * r
            rho0 = rho
            rho = dot_product(r, y)
            p = y + (rho / rho0) * p
            steps = steps + 1
        end do
    end subroutine conjugate_gradient
end module solver

program conjugate
    use solver
    implicit none
    integer, parameter :: n = 50
    real(dp) :: l(n, n), a(n, n), x(n), z(n), ones(n), d(n), e1, e2
    integer :: i, j, k, s1, s2
    call random_seed()
    do k = 1, 6
        call random_number(l)
        do j = 1, n
            do i = 1, n
                if (i < j .or. (i > j .and. l(i, j) > 0.1_dp)) l(i, j) = 0
            end do
            l(j, j) = 0.1_dp + 10 * l(j, j)
        end do
        a = matmul(l, transpose(l))
        call random_number(x)
        ones = 1
        do i = 1, n
            d(i) = 1 / a(i, i)
        end do
        call conjugate_gradient(a, x, ones, z, s1)
        e1 = sqrt(sum((x - matmul(a, z))**2))
        call conjugate_gradient(a, x, d, z, s2)
        e2 = sqrt(sum((x - matmul(a, z))**2))
        print "(a, i0, a, i4, a, es8.1, a, i4, a, es8.1)", "Matrix ", k, ": without ", s1, " steps, error ", e1, "; with ", s2, " steps, error ", e2
    end do
end program conjugate
