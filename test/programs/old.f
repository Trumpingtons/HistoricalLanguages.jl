C     OLD FORTRAN: A SORT, A BISECTION, COMMON, DATA AND A COMPUTED GO TO
      PROGRAM OLD
      EXTERNAL F
      COMMON /WORK/ V(8), NV
      DIMENSION B(4, 4), C(4)
      DATA V /5.0, 3.0, 8.0, 1.0, 9.0, 2.0, 7.0, 4.0/, NV /8/
      DATA B /4., 1., 0., 1., 1., 5., 2., 0., 0., 2., 6., 1., 1., 0.,
     1        1., 7./
      CALL SORT
      WRITE (6, 10) (V(I), I = 1, NV)
   10 FORMAT (1X, 8F5.1)
      CALL BISECT(F, 0.0, 2.0, ROOT, ITER)
      WRITE (6, 20) ROOT, ITER
   20 FORMAT (' ROOT', F10.6, I4)
      DO 30 I = 1, 4
   30 C(I) = I
      CALL GAUSS(B, C, 4)
      WRITE (6, 40) C
   40 FORMAT (4F9.5)
      DO 90 K = 1, 4
      GO TO (50, 60, 70), K
      WRITE (6, *) 'OTHER', K
      GO TO 90
   50 WRITE (6, *) 'ONE'
      GO TO 90
   60 WRITE (6, *) 'TWO'
   70 WRITE (6, *) 'TWO OR THREE'
   90 CONTINUE
      N = 0
  100 N = N + 1
      IF (N * N - 50) 100, 110, 110
  110 WRITE (6, *) N
      END
      SUBROUTINE SORT
      COMMON /WORK/ V(8), NV
    5 ISW = 0
      DO 10 I = 2, NV
      IF (V(I) .GE. V(I - 1)) GO TO 10
      T = V(I)
      V(I) = V(I - 1)
      V(I - 1) = T
      ISW = 1
   10 CONTINUE
      IF (ISW .NE. 0) GO TO 5
      RETURN
      END
      SUBROUTINE BISECT(FUN, A, B, X, N)
      XL = A
      XR = B
      N = 0
   10 X = 0.5 * (XL + XR)
      N = N + 1
      IF (FUN(XL) * FUN(X)) 20, 40, 30
   20 XR = X
      GO TO 35
   30 XL = X
   35 IF (XR - XL .GT. 1.0E-5) GO TO 10
   40 RETURN
      END
      FUNCTION F(X)
      F = X ** 2 - 2.0
      RETURN
      END
      SUBROUTINE GAUSS(A, B, N)
      DIMENSION A(N, N), B(N)
      NM1 = N - 1
      DO 30 K = 1, NM1
      KP1 = K + 1
      DO 20 I = KP1, N
      Q = A(I, K) / A(K, K)
      DO 10 J = K, N
   10 A(I, J) = A(I, J) - Q * A(K, J)
   20 B(I) = B(I) - Q * B(K)
   30 CONTINUE
      DO 50 II = 1, N
      I = N + 1 - II
      S = B(I)
      IP1 = I + 1
      IF (I .EQ. N) GO TO 50
      DO 40 J = IP1, N
   40 S = S - A(I, J) * B(J)
   50 B(I) = S / A(I, I)
      END
