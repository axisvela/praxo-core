module praxo_contract04_sha256
  use iso_fortran_env, only: int64
  implicit none
  private
  public :: contract04_sha256_hex

  integer(int64), parameter :: MASK32 = 4294967295_int64
  integer(int64), parameter :: K(64) = [ &
    1116352408_int64, 1899447441_int64, 3049323471_int64, 3921009573_int64, &
    961987163_int64, 1508970993_int64, 2453635748_int64, 2870763221_int64, &
    3624381080_int64, 310598401_int64, 607225278_int64, 1426881987_int64, &
    1925078388_int64, 2162078206_int64, 2614888103_int64, 3248222580_int64, &
    3835390401_int64, 4022224774_int64, 264347078_int64, 604807628_int64, &
    770255983_int64, 1249150122_int64, 1555081692_int64, 1996064986_int64, &
    2554220882_int64, 2821834349_int64, 2952996808_int64, 3210313671_int64, &
    3336571891_int64, 3584528711_int64, 113926993_int64, 338241895_int64, &
    666307205_int64, 773529912_int64, 1294757372_int64, 1396182291_int64, &
    1695183700_int64, 1986661051_int64, 2177026350_int64, 2456956037_int64, &
    2730485921_int64, 2820302411_int64, 3259730800_int64, 3345764771_int64, &
    3516065817_int64, 3600352804_int64, 4094571909_int64, 275423344_int64, &
    430227734_int64, 506948616_int64, 659060556_int64, 883997877_int64, &
    958139571_int64, 1322822218_int64, 1537002063_int64, 1747873779_int64, &
    1955562222_int64, 2024104815_int64, 2227730452_int64, 2361852424_int64, &
    2428436474_int64, 2756734187_int64, 3204031479_int64, 3329325298_int64]
contains
  function rotr(value, bits) result(rotated)
    integer(int64), intent(in) :: value
    integer, intent(in) :: bits
    integer(int64) :: rotated
    rotated = ior(iand(ishft(value, -bits), MASK32), &
      iand(ishft(value, 32 - bits), MASK32))
  end function

  function contract04_sha256_hex(text) result(digest)
    character(*), intent(in) :: text
    character(:), allocatable :: digest
    integer(int64), allocatable :: data(:)
    integer(int64) :: w(64), state(8), a, b, c, d, e, f, g, h
    integer(int64) :: s0, s1, choice, majority, temp1, temp2, bit_length
    integer :: nbytes, padded, offset, i, group, status
    character(*), parameter :: hex = '0123456789abcdef'
    character(64) :: buffer
    nbytes = len(text)
    bit_length = int(nbytes, int64) * 8_int64
    padded = nbytes + 1
    do while (mod(padded, 64) /= 56)
      padded = padded + 1
    end do
    padded = padded + 8
    allocate(data(padded))
    data = 0_int64
    do i = 1, nbytes
      data(i) = int(iachar(text(i:i)), int64)
    end do
    data(nbytes + 1) = 128_int64
    do i = 1, 8
      data(padded - 8 + i) = iand(ishft(bit_length, -8 * (8 - i)), 255_int64)
    end do
    state = [ &
      1779033703_int64, 3144134277_int64, 1013904242_int64, 2773480762_int64, &
      1359893119_int64, 2600822924_int64, 528734635_int64, 1541459225_int64]
    do offset = 1, padded, 64
      do i = 1, 16
        group = offset + (i - 1) * 4
        w(i) = iand(data(group), 255_int64) * 16777216_int64 + &
          iand(data(group + 1), 255_int64) * 65536_int64 + &
          iand(data(group + 2), 255_int64) * 256_int64 + &
          iand(data(group + 3), 255_int64)
      end do
      do i = 17, 64
        s0 = ieor(ieor(rotr(w(i - 15), 7), rotr(w(i - 15), 18)), ishft(w(i - 15), -3))
        s1 = ieor(ieor(rotr(w(i - 2), 17), rotr(w(i - 2), 19)), ishft(w(i - 2), -10))
        w(i) = iand(w(i - 16) + s0 + w(i - 7) + s1, MASK32)
      end do
      a = state(1); b = state(2); c = state(3); d = state(4)
      e = state(5); f = state(6); g = state(7); h = state(8)
      do i = 1, 64
        s1 = ieor(ieor(rotr(e, 6), rotr(e, 11)), rotr(e, 25))
        choice = ieor(iand(e, f), iand(ieor(e, MASK32), g))
        temp1 = iand(h + s1 + choice + K(i) + w(i), MASK32)
        s0 = ieor(ieor(rotr(a, 2), rotr(a, 13)), rotr(a, 22))
        majority = ieor(ieor(iand(a, b), iand(a, c)), iand(b, c))
        temp2 = iand(s0 + majority, MASK32)
        h = g; g = f; f = e; e = iand(d + temp1, MASK32)
        d = c; c = b; b = a; a = iand(temp1 + temp2, MASK32)
      end do
      state(1) = iand(state(1) + a, MASK32)
      state(2) = iand(state(2) + b, MASK32)
      state(3) = iand(state(3) + c, MASK32)
      state(4) = iand(state(4) + d, MASK32)
      state(5) = iand(state(5) + e, MASK32)
      state(6) = iand(state(6) + f, MASK32)
      state(7) = iand(state(7) + g, MASK32)
      state(8) = iand(state(8) + h, MASK32)
    end do
    status = 1
    do i = 1, 8
      do group = 0, 7
        w(1) = iand(ishft(state(i), -(28 - group * 4)), 15_int64)
        buffer(status:status) = hex(int(w(1)) + 1:int(w(1)) + 1)
        status = status + 1
      end do
    end do
    digest = buffer
  end function
end module
