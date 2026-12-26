! Functions given as arguments, a derived type, optional arguments, recursion and arrays with bounds of their own
module quadrature
    implicit none
    integer, parameter :: dp = kind(1.0d0)
    type interval
        real(dp) :: low, high
    end type interval
    abstract interface
        real(dp) function curve(x)
            import dp
            real(dp), intent(in) :: x
        end function curve
    end interface
contains
    real(dp) function wave(x)
        real(dp), intent(in) :: x
        wave = sin(x)
    end function wave
    real(dp) function simpson(f, where, parts) result(area)
        procedure(curve) :: f
        type(interval), intent(in) :: where
        integer, intent(in), optional :: parts
        integer :: n, i
        real(dp) :: h
        n = 10
        if (present(parts)) n = parts
        h = (where%high - where%low) / n
        area = f(where%low) + f(where%high)
        do i = 1, n - 1
            area = area + merge(4, 2, mod(i, 2) == 1) * f(where%low + i * h)
        end do
        area = area * h / 3
    end function simpson
    recursive integer function factorial(n) result(product)
        integer, intent(in) :: n
        product = 1
        if (n > 1) product = n * factorial(n - 1)
    end function factorial
    subroutine swap(a, b)
        integer, intent(inout) :: a, b
        integer :: kept
        kept = a
        a = b
        b = kept
    end subroutine swap
end module quadrature
program integral
    use quadrature
    implicit none
    type(interval) :: half
    real(dp) :: v(-1:2)
    integer :: i, a, b
    half = interval(0.0_dp, acos(-1.0_dp))
    write (*, '(f10.6, f10.6)') simpson(wave, half), simpson(wave, half, 100)
    write (*, '(i6)') factorial(6)
    do i = -1, 2
        v(i) = i**2
    end do
    where (v > 1) v = -v
    write (*, '(4f5.1)') v
    a = 1
    b = 2
    call swap(a, b)
    print *, a, b, sum(v), maxval(v)
end program integral
