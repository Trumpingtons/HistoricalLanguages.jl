C     CONTINUED CARDS AND HOLLERITH TEXTS
      PROGRAM CARD
      DO 5 J = 1, 3
      X = 1.5 * J
      WRITE (6, 100) J, X, X * X,
     1               X * X * X
    5 CONTINUE
  100 FORMAT (4H J =, I3, 5X, 3HX =, F6.2, 2(3H, ,,
     1        F8.3))
      IF (X .GT. 2.0) WRITE (*, 200)
  200 FORMAT (1X, 'A TEXT WITH A ''QUOTE'' AND A COMMA, IN THE FORMAT')
      WRITE (6, *) J
      STOP
      END
