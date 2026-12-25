program ras_geom_preprocess
  use, intrinsic :: iso_fortran_env, only: real64, int32
  use, intrinsic :: iso_c_binding
  use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
  use geom_preprocess_htab_subgrid_engine
  use geom_2d_pipe_struct_mod
  implicit none

  interface
    subroutine gp_init_runtime() bind(C, name="gp_init_runtime")
    end subroutine gp_init_runtime

    function gp_h5_open(path, rw) bind(C, name="gp_h5_open")
      import :: c_char, c_int32_t, c_int64_t
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t), value :: rw
      integer(c_int64_t) :: gp_h5_open
    end function gp_h5_open

    subroutine gp_h5_close(fid) bind(C, name="gp_h5_close")
      import :: c_int64_t
      integer(c_int64_t), value :: fid
    end subroutine gp_h5_close

    function gp_h5_get_root_units(fid) bind(C, name="gp_h5_get_root_units")
      import :: c_int64_t, c_int32_t
      integer(c_int64_t), value :: fid
      integer(c_int32_t) :: gp_h5_get_root_units
    end function gp_h5_get_root_units

    function gp_h5_check_2d_only(fid) bind(C, name="gp_h5_check_2d_only")
      import :: c_int64_t, c_int32_t
      integer(c_int64_t), value :: fid
      integer(c_int32_t) :: gp_h5_check_2d_only
    end function gp_h5_check_2d_only

    function gp_h5_dset_dims(fid, path, d0, d1) bind(C, name="gp_h5_dset_dims")
      import :: c_int64_t, c_char, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t), intent(out) :: d0, d1
      integer(c_int32_t) :: gp_h5_dset_dims
    end function gp_h5_dset_dims

    function gp_h5_read_i32(fid, path, out_arr) bind(C, name="gp_h5_read_i32")
      import :: c_int64_t, c_char, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t), intent(out) :: out_arr(*)
      integer(c_int32_t) :: gp_h5_read_i32
    end function gp_h5_read_i32

    function gp_h5_read_f32(fid, path, out_arr) bind(C, name="gp_h5_read_f32")
      import :: c_int64_t, c_char, c_float, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      real(c_float), intent(out) :: out_arr(*)
      integer(c_int32_t) :: gp_h5_read_f32
    end function gp_h5_read_f32

    function gp_h5_read_xs_attrs(fid, n_xs, river16, reach16, rs8, name16, &
        len_l, len_c, len_r, lb, rb, contr, expan, hp_cnt, hp_z0, hp_dz, &
        hp_lob, hp_ch, hp_rob) bind(C, name="gp_h5_read_xs_attrs")
      import :: c_int64_t, c_int32_t, c_char, c_float
      integer(c_int64_t), value :: fid
      integer(c_int32_t), value :: n_xs
      character(kind=c_char), intent(out) :: river16(*), reach16(*), rs8(*), name16(*)
      real(c_float), intent(out) :: len_l(*), len_c(*), len_r(*), lb(*), rb(*)
      real(c_float), intent(out) :: contr(*), expan(*), hp_z0(*), hp_dz(*)
      integer(c_int32_t), intent(out) :: hp_cnt(*), hp_lob(*), hp_ch(*), hp_rob(*)
      integer(c_int32_t) :: gp_h5_read_xs_attrs
    end function gp_h5_read_xs_attrs

    function gp_h5_read_ineff_blocks(fid, n_blk, l_sta, r_sta, elev, perm) &
        bind(C, name="gp_h5_read_ineff_blocks")
      import :: c_int64_t, c_int32_t, c_float
      integer(c_int64_t), value :: fid
      integer(c_int32_t), value :: n_blk
      real(c_float), intent(out) :: l_sta(*), r_sta(*), elev(*)
      integer(c_int32_t), intent(out) :: perm(*)
      integer(c_int32_t) :: gp_h5_read_ineff_blocks
    end function gp_h5_read_ineff_blocks

    function gp_h5_read_sa_names(fid, n_sa, names16) bind(C, name="gp_h5_read_sa_names")
      import :: c_int64_t, c_int32_t, c_char
      integer(c_int64_t), value :: fid
      integer(c_int32_t), value :: n_sa
      character(kind=c_char), intent(out) :: names16(*)
      integer(c_int32_t) :: gp_h5_read_sa_names
    end function gp_h5_read_sa_names

    function gp_h5_write_i32_1d(fid, path, n, data) bind(C, name="gp_h5_write_i32_1d")
      import :: c_int64_t, c_char, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t), value :: n
      integer(c_int32_t), intent(in) :: data(*)
      integer(c_int32_t) :: gp_h5_write_i32_1d
    end function gp_h5_write_i32_1d

    function gp_h5_write_i32_2d(fid, path, n0, n1, data) bind(C, name="gp_h5_write_i32_2d")
      import :: c_int64_t, c_char, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t), value :: n0, n1
      integer(c_int32_t), intent(in) :: data(*)
      integer(c_int32_t) :: gp_h5_write_i32_2d
    end function gp_h5_write_i32_2d

    function gp_h5_write_f32_1d(fid, path, n, data) bind(C, name="gp_h5_write_f32_1d")
      import :: c_int64_t, c_char, c_int32_t, c_float
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t), value :: n
      real(c_float), intent(in) :: data(*)
      integer(c_int32_t) :: gp_h5_write_f32_1d
    end function gp_h5_write_f32_1d

    function gp_h5_write_f32_2d(fid, path, n0, n1, data) bind(C, name="gp_h5_write_f32_2d")
      import :: c_int64_t, c_char, c_int32_t, c_float
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t), value :: n0, n1
      real(c_float), intent(in) :: data(*)
      integer(c_int32_t) :: gp_h5_write_f32_2d
    end function gp_h5_write_f32_2d

    function gp_h5_write_xsec_value(fid, nrows, data) bind(C, name="gp_h5_write_xsec_value")
      import :: c_int64_t, c_int32_t, c_float
      integer(c_int64_t), value :: fid
      integer(c_int32_t), value :: nrows
      real(c_float), intent(in) :: data(*)
      integer(c_int32_t) :: gp_h5_write_xsec_value
    end function gp_h5_write_xsec_value

    function gp_h5_write_xsec_value_u(fid, nrows, data, is_si) bind(C, name="gp_h5_write_xsec_value_u")
      import :: c_int64_t, c_int32_t, c_float
      integer(c_int64_t), value :: fid
      integer(c_int32_t), value :: nrows, is_si
      real(c_float), intent(in) :: data(*)
      integer(c_int32_t) :: gp_h5_write_xsec_value_u
    end function gp_h5_write_xsec_value_u

    function gp_h5_write_cell_value_u(fid, path, nrows, data, is_si) bind(C, name="gp_h5_write_cell_value_u")
      import :: c_int64_t, c_int32_t, c_char, c_float
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t), value :: nrows, is_si
      real(c_float), intent(in) :: data(*)
      integer(c_int32_t) :: gp_h5_write_cell_value_u
    end function gp_h5_write_cell_value_u

    function gp_h5_path_exists(fid, path) bind(C, name="gp_h5_path_exists")
      import :: c_int64_t, c_int32_t, c_char
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t) :: gp_h5_path_exists
    end function gp_h5_path_exists

    function gp_h5_ensure_group(fid, path) bind(C, name="gp_h5_ensure_group")
      import :: c_int64_t, c_int32_t, c_char
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t) :: gp_h5_ensure_group
    end function gp_h5_ensure_group

    function gp_h5_set_attr_i32(fid, obj_path, attr_name, val) bind(C, name="gp_h5_set_attr_i32")
      import :: c_int64_t, c_int32_t, c_char
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: obj_path(*), attr_name(*)
      integer(c_int32_t), value :: val
      integer(c_int32_t) :: gp_h5_set_attr_i32
    end function gp_h5_set_attr_i32

    function gp_h5_set_attr_str_scalar(fid, obj_path, attr_name, val) bind(C, name="gp_h5_set_attr_str_scalar")
      import :: c_int64_t, c_int32_t, c_char
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: obj_path(*), attr_name(*), val(*)
      integer(c_int32_t) :: gp_h5_set_attr_str_scalar
    end function gp_h5_set_attr_str_scalar

    function gp_h5_set_attr_str_1d(fid, obj_path, attr_name, n, str_len, flat_vals) bind(C, name="gp_h5_set_attr_str_1d")
      import :: c_int64_t, c_int32_t, c_char
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: obj_path(*), attr_name(*), flat_vals(*)
      integer(c_int32_t), value :: n, str_len
      integer(c_int32_t) :: gp_h5_set_attr_str_1d
    end function gp_h5_set_attr_str_1d

    function gp_h5_write_str_1d(fid, path, n, str_len, data) bind(C, name="gp_h5_write_str_1d")
      import :: c_int64_t, c_int32_t, c_char
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*), data(*)
      integer(c_int32_t), value :: n, str_len
      integer(c_int32_t) :: gp_h5_write_str_1d
    end function gp_h5_write_str_1d

    function gp_h5_write_node_attributes(fid, n_nodes, river16, reach16, station8, &
        name16, type16, snet_type) bind(C, name="gp_h5_write_node_attributes")
      import :: c_int64_t, c_int32_t, c_char
      integer(c_int64_t), value :: fid
      integer(c_int32_t), value :: n_nodes
      character(kind=c_char), intent(in) :: river16(*), reach16(*), station8(*), name16(*), type16(*)
      integer(c_int32_t), intent(in) :: snet_type(*)
      integer(c_int32_t) :: gp_h5_write_node_attributes
    end function gp_h5_write_node_attributes

    function gp_h5_read_struct_info(fid, max_st, n_st_out, snn_id, st_type16, grp64, &
        us_type16, ds_type16, us_sa32, ds_sa32) bind(C, name="gp_h5_read_struct_info")
      import :: c_int64_t, c_int32_t, c_char
      integer(c_int64_t), value :: fid
      integer(c_int32_t), value :: max_st
      integer(c_int32_t), intent(out) :: n_st_out, snn_id(*)
      character(kind=c_char), intent(out) :: st_type16(*), grp64(*), us_type16(*), ds_type16(*), us_sa32(*), ds_sa32(*)
      integer(c_int32_t) :: gp_h5_read_struct_info
    end function gp_h5_read_struct_info
  end interface

  integer :: argc, dot_idx, p_idx, force_2d, ia
  character(len=512) :: arg1, arg2, arg_i, prefix, ext3, xfile, hdf_file
  logical :: exists_x, exists_h
  integer(c_int64_t) :: fid
  integer(c_int32_t) :: chk2d, is_si, unit_sys
  integer(c_int32_t) :: xnn_is_si, n_xnn_xs

  call gp_init_runtime()

  ! Parse CLI arguments: <geom_hdf_path> [xNN_ext] [--preprocess-2d]
  argc = command_argument_count()
  arg1 = ''
  arg2 = ''
  force_2d = 0
  do ia = 1, argc
    call get_command_argument(ia, arg_i)
    if (trim(arg_i) == '--preprocess-2d') then
      force_2d = 1
    else if (len_trim(arg1) == 0) then
      arg1 = arg_i
    else if (len_trim(arg2) == 0) then
      arg2 = arg_i
    end if
  end do

  if (len_trim(arg1) == 0) then
    hdf_file = 'io.tmp.hdf'
    xfile = 'io.x'
  else
    hdf_file = trim(arg1)
    p_idx = index(hdf_file, '.tmp', back=.true.)
    if (p_idx > 1) then
      prefix = hdf_file(1:p_idx-1)
    else
      dot_idx = index(hdf_file, '.', back=.true.)
      if (dot_idx > 1) then
        prefix = hdf_file(1:dot_idx-1)
      else
        prefix = hdf_file
      end if
    end if
    ! Strip .pNN suffix if prefix ends with .pNN and arg2 is xNN
    dot_idx = index(prefix, '.', back=.true.)
    if (dot_idx > 1 .and. len_trim(prefix) - dot_idx == 3) then
      if (prefix(dot_idx+1:dot_idx+1) == 'p' .or. prefix(dot_idx+1:dot_idx+1) == 'P') then
        prefix = prefix(1:dot_idx-1)
      end if
    end if
    if (len_trim(arg2) > 0) then
      ext3 = trim(arg2)
    else
      ext3 = 'x01'
    end if
    xfile = trim(prefix) // '.' // trim(ext3)
  end if

  inquire(file=trim(xfile), exist=exists_x)
  if (.not. exists_x .and. force_2d == 0) then
    write(*, '(A)') 'Error trying to read input file: ' // trim(xfile)
    stop 29
  end if

  inquire(file=trim(hdf_file), exist=exists_h)
  if (.not. exists_h) then
    write(*, '(A)') 'HDF_ERROR trying to use HDF output file'
    write(*, '(A)') 'Subroutine READ_HDF'
    stop 1
  end if

  write(*, '(A)') 'RiverWorkbench | Geometry'

  fid = gp_h5_open(cstr(trim(hdf_file)), 1_c_int32_t)
  if (fid < 0) then
    write(*, '(A)') 'HDF_ERROR trying to use HDF output file'
    write(*, '(A)') 'Subroutine READ_HDF'
    stop 1
  end if

  chk2d = gp_h5_check_2d_only(fid)
  if (chk2d < 0) then
    write(*, '(A)') 'HDF_ERROR trying to use HDF output file'
    write(*, '(A)') 'Subroutine READ_HDF'
    call gp_h5_close(fid)
    stop 0
  end if

  xnn_is_si = 0; n_xnn_xs = 0
  if (exists_x) call probe_xnn_header(trim(xfile), xnn_is_si, n_xnn_xs)
  is_si = gp_h5_get_root_units(fid)
  if (xnn_is_si /= 0) is_si = 1
  unit_sys = merge(GP_UNIT_SI, GP_UNIT_US, is_si /= 0)

  if (exists_x) call run_1d_preprocess(fid, trim(xfile), unit_sys, is_si, chk2d)
  call run_2d_subgrid_preprocess(fid, trim(hdf_file), is_si, force_2d)
  call run_pipe_preprocess(fid, is_si)

  call gp_h5_close(fid)
  write(*, '(A)') ' IBOPER= Finished'
  write(*, '(A)') ''
  write(*, '(A)') 'Finished Processing Geometry'

contains

  function cstr(s) result(res)
    character(len=*), intent(in) :: s
    character(kind=c_char) :: res(len_trim(s) + 1)
    integer :: ii, nn
    nn = len_trim(s)
    do ii = 1, nn
      res(ii) = s(ii:ii)
    end do
    res(nn + 1) = c_null_char
  end function cstr

  subroutine read_i8_val(line, idx1, val, ok)
    character(len=*), intent(in) :: line
    integer, intent(in) :: idx1
    integer, intent(out) :: val
    logical, intent(out) :: ok
    integer :: p1, p2, ios
    character(len=8) :: fld
    val = 0; ok = .false.
    p1 = (idx1 - 1) * 8 + 1
    if (p1 > len(line)) return
    p2 = min(len(line), p1 + 7)
    fld = adjustl(line(p1:p2))
    if (len_trim(fld) == 0) return
    read(fld, *, iostat=ios) val
    ok = (ios == 0)
  end subroutine read_i8_val

  subroutine read_f16_val(line, idx1, val, ok)
    character(len=*), intent(in) :: line
    integer, intent(in) :: idx1
    real(real64), intent(out) :: val
    logical, intent(out) :: ok
    integer :: p1, p2, ios
    character(len=16) :: fld
    val = 0.0_real64; ok = .false.
    p1 = (idx1 - 1) * 16 + 1
    if (p1 > len(line)) return
    p2 = min(len(line), p1 + 15)
    fld = adjustl(line(p1:p2))
    if (len_trim(fld) == 0) return
    read(fld, *, iostat=ios) val
    ok = (ios == 0)
  end subroutine read_f16_val

  subroutine pad_var_arr(n, w, src, dst)
    integer, intent(in) :: n, w
    character(len=*), intent(in) :: src(n)
    character(kind=c_char), intent(out) :: dst(w * max(1, n))
    integer :: i, k, nn
    dst = ' '
    do i = 1, n
      nn = min(w, len_trim(src(i)))
      do k = 1, nn
        dst((i - 1) * w + k) = src(i)(k:k)
      end do
    end do
  end subroutine pad_var_arr

  subroutine probe_xnn_header(xpath, xnn_is_si, n_xnn_xs)
    character(len=*), intent(in) :: xpath
    integer(c_int32_t), intent(out) :: xnn_is_si, n_xnn_xs
    integer :: u, ios_l, ln, ityp
    character(len=512) :: line
    character(len=16) :: t1, t2, t3, t4

    xnn_is_si = 0
    n_xnn_xs = 0
    open(newunit=u, file=trim(xpath), status='old', action='read', iostat=ios_l)
    if (ios_l /= 0) return
    ln = 0
    do
      read(u, '(A)', iostat=ios_l) line
      if (ios_l /= 0) exit
      ln = ln + 1
      if (ln == 7) then
        t1 = ''; t2 = ''; t3 = ''; t4 = ''
        read(line, *, iostat=ios_l) t1, t2, t3, t4
        if (ios_l == 0 .and. trim(adjustl(t4)) == 'T') xnn_is_si = 1
      end if
      if (len_trim(line) >= 8 .and. line(1:4) == 'NODE') then
        read(line(5:8), *, iostat=ios_l) ityp
        if (ios_l == 0 .and. ityp == 1) n_xnn_xs = n_xnn_xs + 1
      end if
    end do
    close(u)
  end subroutine probe_xnn_header

  subroutine read_f8_val(line, idx1, val, ok)
    character(len=*), intent(in) :: line
    integer, intent(in) :: idx1
    real(real64), intent(out) :: val
    logical, intent(out) :: ok
    integer :: c0, c1, ios_l
    character(len=8) :: sub
    ok = .false.
    val = 0.0_real64
    c0 = (idx1 - 1) * 8 + 1
    c1 = idx1 * 8
    if (c0 > len(line)) return
    sub = line(c0:min(c1, len(line)))
    if (len_trim(sub) == 0) return
    read(sub, *, iostat=ios_l) val
    if (ios_l == 0) ok = .true.
  end subroutine read_f8_val

  subroutine compute_qd_stations(sta_min, lb, rb, sta_max, nl, nc, nr, &
      ni, in_l, in_r, lev_lon, lev_lsta, lev_ron, lev_rsta, n_out, out_sta)
    real(real64), intent(in) :: sta_min, lb, rb, sta_max
    integer, intent(in) :: nl, nc, nr, ni
    real(real64), intent(in) :: in_l(*), in_r(*), lev_lsta, lev_rsta
    logical, intent(in) :: lev_lon, lev_ron
    integer, intent(out) :: n_out
    real(real64), intent(out) :: out_sta(24)

    real(real64) :: r_sta(64, 3), step, dx, ratio, brk(32), tmp, xval
    integer :: n_sta(3), r_lim(3), n_sub(64, 3), n_brk, i, j, k, n_int, ntot
    logical :: inserted

    n_sta = 0
    r_sta = 0.0_real64
    r_lim(1) = max(1, nl)
    r_lim(2) = max(1, nc)
    r_lim(3) = max(1, nr)

    if (lb > sta_min + 1.0e-9_real64) then
      n_sta(1) = 2; r_sta(1, 1) = sta_min; r_sta(2, 1) = lb
    end if
    if (rb > lb + 1.0e-9_real64) then
      n_sta(2) = 2; r_sta(1, 2) = lb; r_sta(2, 2) = rb
    else if (sta_max > sta_min + 1.0e-9_real64 .and. n_sta(1) == 0) then
      n_sta(2) = 2; r_sta(1, 2) = sta_min; r_sta(2, 2) = sta_max
    end if
    if (sta_max > rb + 1.0e-9_real64 .and. rb > sta_min + 1.0e-9_real64) then
      n_sta(3) = 2; r_sta(1, 3) = rb; r_sta(2, 3) = sta_max
    end if

    n_brk = 0
    do i = 1, ni
      if (n_brk + 2 <= 32) then
        n_brk = n_brk + 1; brk(n_brk) = in_l(i)
        n_brk = n_brk + 1; brk(n_brk) = in_r(i)
      end if
    end do
    if (lev_lon .and. n_brk < 32) then; n_brk = n_brk + 1; brk(n_brk) = lev_lsta; end if
    if (lev_ron .and. n_brk < 32) then; n_brk = n_brk + 1; brk(n_brk) = lev_rsta; end if

    do i = 1, n_brk - 1
      do j = i + 1, n_brk
        if (brk(j) < brk(i)) then
          tmp = brk(i); brk(i) = brk(j); brk(j) = tmp
        end if
      end do
    end do

    do i = 1, n_brk
      xval = brk(i)
      inserted = .false.
      do k = 1, 3
        if (inserted .or. n_sta(k) < 2) cycle
        if (xval > r_sta(1, k) + 1.0e-6_real64 .and. xval < r_sta(n_sta(k), k) - 1.0e-6_real64) then
          do j = 1, n_sta(k)
            if (abs(r_sta(j, k) - xval) <= 1.0e-6_real64) then
              inserted = .true.; exit
            end if
          end do
          if (.not. inserted .and. n_sta(k) < 64) then
            do j = 2, n_sta(k)
              if (r_sta(j, k) > xval) then
                r_sta(j+1:n_sta(k)+1, k) = r_sta(j:n_sta(k), k)
                r_sta(j, k) = xval
                n_sta(k) = n_sta(k) + 1
                inserted = .true.; exit
              end if
            end do
          end if
        end if
      end do
    end do

    n_sub = 0
    do k = 1, 3
      if (n_sta(k) < 2) cycle
      step = (r_sta(n_sta(k), k) - r_sta(1, k)) / real(r_lim(k), real64)
      if (step <= 1.0e-9_real64) cycle
      do j = 1, n_sta(k) - 1
        dx = r_sta(j + 1, k) - r_sta(j, k)
        ratio = dx / step - 1.0_real64
        if (ratio >= 0.5_real64) then
          n_int = nint(ratio)
          n_sub(j, k) = max(0, n_int)
        end if
      end do
    end do

    ! Cap total slices at 23 so output fits Flow Distribution schema
    ntot = 0
    do k = 1, 3
      if (n_sta(k) >= 2) then
        ntot = ntot + n_sta(k) - 1 + sum(n_sub(1:n_sta(k)-1, k))
      end if
    end do
    do while (ntot > 23)
      j = 0
      do k = 1, 3
        if (n_sta(k) >= 2) then
          do i = 1, n_sta(k) - 1
            if (n_sub(i, k) > 0) then
              n_sub(i, k) = n_sub(i, k) - 1
              ntot = ntot - 1
              j = 1
              if (ntot <= 23) exit
            end if
          end do
        end if
        if (ntot <= 23) exit
      end do
      if (j == 0) exit
    end do

    n_out = 0
    out_sta = 0.0_real64
    do k = 1, 3
      if (n_sta(k) < 2) cycle
      if (n_out == 0) then
        n_out = 1
        out_sta(1) = r_sta(1, k)
      end if
      do j = 1, n_sta(k) - 1
        dx = (r_sta(j + 1, k) - r_sta(j, k)) / real(n_sub(j, k) + 1, real64)
        do i = 1, n_sub(j, k)
          if (n_out < 24) then
            n_out = n_out + 1
            out_sta(n_out) = r_sta(j, k) + real(i, real64) * dx
          end if
        end do
        if (n_out < 24) then
          n_out = n_out + 1
          out_sta(n_out) = r_sta(j + 1, k)
        end if
      end do
    end do
    n_out = max(0, n_out - 1)
  end subroutine compute_qd_stations

  subroutine parse_xnn_all(xpath, max_nodes, max_xs, max_sa, max_rch, max_junc, &
      max_rcf, max_rc_info, max_rc_vals, &
      n_sa_out, sa_names, sa_is_2d, &
      n_con_out, con_names, &
      n_nodes_out, nd_riv, nd_rch, nd_rs, nd_nm, nd_typ, nd_snet, &
      n_xs_out, x_riv, x_rch, x_rs, x_ll, x_lc, x_lr, x_lb, x_rb, x_ct, x_ex, &
      x_z0, x_dz, x_cnt, x_nl, x_nc, x_nr, x_pilot, &
      x_nse, x_se_sta, x_se_elv, x_nmn, x_mn_sta, x_mn_val, &
      x_nin, x_in_l, x_in_r, x_in_el, x_in_perm, &
      x_lev_lon, x_lev_lsta, x_lev_lel, x_lev_ron, x_lev_rsta, x_lev_rel, &
      n_rch_out, rch_n1, rch_n2, rch_riv, rch_to_sa, &
      n_junc_out, j_nup, j_ndn, j_up, j_dn, j_len, &
      n_rcf_out, rcf_node, rcf_n_info, rcf_info, rcf_n_vals, rcf_vals)
    character(len=*), intent(in) :: xpath
    integer, intent(in) :: max_nodes, max_xs, max_sa, max_rch, max_junc, max_rcf, max_rc_info, max_rc_vals
    integer, intent(out) :: n_sa_out, n_con_out, n_nodes_out, n_xs_out, n_rch_out, n_junc_out, n_rcf_out
    character(len=16), intent(out) :: sa_names(max_sa), con_names(max_sa)
    logical, intent(out) :: sa_is_2d(max_sa)
    character(len=16), intent(out) :: nd_riv(max_nodes), nd_rch(max_nodes), nd_nm(max_nodes), nd_typ(max_nodes)
    character(len=8), intent(out) :: nd_rs(max_nodes)
    integer(c_int32_t), intent(out) :: nd_snet(max_nodes)
    character(len=16), intent(out) :: x_riv(max_xs), x_rch(max_xs)
    character(len=8), intent(out) :: x_rs(max_xs)
    real(real64), intent(out) :: x_ll(max_xs), x_lc(max_xs), x_lr(max_xs), x_lb(max_xs), x_rb(max_xs)
    real(real64), intent(out) :: x_ct(max_xs), x_ex(max_xs), x_z0(max_xs), x_dz(max_xs)
    integer, intent(out) :: x_cnt(max_xs), x_nl(max_xs), x_nc(max_xs), x_nr(max_xs)
    logical, intent(out) :: x_pilot(max_xs)
    integer, intent(out) :: x_nse(max_xs), x_nmn(max_xs), x_nin(max_xs)
    real(real64), intent(out) :: x_se_sta(600, max_xs), x_se_elv(600, max_xs)
    real(real64), intent(out) :: x_mn_sta(32, max_xs), x_mn_val(32, max_xs)
    real(real64), intent(out) :: x_in_l(16, max_xs), x_in_r(16, max_xs), x_in_el(16, max_xs)
    integer, intent(out) :: x_in_perm(16, max_xs)
    logical, intent(out) :: x_lev_lon(max_xs), x_lev_ron(max_xs)
    real(real64), intent(out) :: x_lev_lsta(max_xs), x_lev_lel(max_xs), x_lev_rsta(max_xs), x_lev_rel(max_xs)
    integer, intent(out) :: rch_n1(max_rch), rch_n2(max_rch), rch_to_sa(max_rch)
    character(len=16), intent(out) :: rch_riv(max_rch)
    integer, intent(out) :: j_nup(max_junc), j_ndn(max_junc), j_up(5, max_junc), j_dn(5, max_junc)
    real(real64), intent(out) :: j_len(18, max_junc)
    integer, intent(out) :: rcf_node(max_rcf), rcf_n_info(max_rcf), rcf_info(2, max_rc_info, max_rcf), rcf_n_vals(max_rcf)
    real(c_float), intent(out) :: rcf_vals(2, max_rc_vals, max_rcf)

    integer :: u, ios_l, sec, ii, k, nse_x, nman_x, nlines, n_obs, n_in_b, cnt_v, ityp, np, fidx
    integer :: r1, r2, sa_id, cur_xs, node_idx, rch_idx
    integer :: cur_struct_kind, cur_struct_node, rc_id, n_pts0, n_tw, n_pt, tw_i, rc_off
    character(len=512) :: line, l2, l3, l4
    character(len=16) :: f_l, f_p, t_flag, c_riv, x_riv_tmp
    real(real64) :: v1, v2, z0_v, dz_v
    logical :: ok1, ok2, b1, b2, b_sa_dn, b_sa_up

    n_sa_out = 0; n_con_out = 0; n_nodes_out = 0; n_xs_out = 0; n_rch_out = 0; n_junc_out = 0; n_rcf_out = 0
    nd_riv = ' '; nd_rch = ' '; nd_rs = ' '; nd_nm = ' '; nd_typ = ' '; nd_snet = 0
    sa_names = ' '; sa_is_2d = .false.; con_names = ' '
    x_riv = ' '; x_rch = ' '; x_rs = ' '; x_ll = 0.0_real64; x_lc = 0.0_real64; x_lr = 0.0_real64
    x_lb = 0.0_real64; x_rb = 0.0_real64; x_ct = 0.1_real64; x_ex = 0.3_real64
    x_z0 = 0.0_real64; x_dz = 0.0_real64; x_cnt = 20; x_nl = 1; x_nc = 1; x_nr = 1; x_pilot = .false.
    x_nse = 0; x_nmn = 0; x_nin = 0; x_in_perm = 0
    x_lev_lon = .false.; x_lev_ron = .false.
    x_lev_lsta = 0.0_real64; x_lev_lel = 0.0_real64; x_lev_rsta = 0.0_real64; x_lev_rel = 0.0_real64
    rch_n1 = 0; rch_n2 = 0; rch_to_sa = 0; rch_riv = ' '
    j_nup = 0; j_ndn = 0; j_up = 0; j_dn = 0; j_len = 0.0_real64
    rcf_node = 0; rcf_n_info = 0; rcf_info = 0; rcf_n_vals = 0; rcf_vals = 0.0_c_float

    open(newunit=u, file=trim(xpath), status='old', action='read', iostat=ios_l)
    if (ios_l /= 0) return

    sec = 0
    cur_xs = 0
    cur_struct_kind = 0
    cur_struct_node = 0
    do
      read(u, '(A)', iostat=ios_l) line
      if (ios_l /= 0) exit
      if (index(line, 'Section - Junction Information') > 0) then; sec = 1; cycle; end if
      if (index(line, 'Section - Reach Boundaries') > 0) then; sec = 2; cycle; end if
      if (index(line, 'Section - Storage Area Data') > 0) then; sec = 3; cycle; end if
      if (index(line, 'Section - Storage Area Connection Data') > 0) then; sec = 4; cycle; end if
      if (index(line, 'Section - Pump Station Data') > 0) then; sec = 6; cycle; end if
      if (index(line, 'Section - River Reach Data') > 0) then; sec = 5; cycle; end if
      if (index(line, 'Section - Encroachment') > 0 .or. index(line, 'Section - Observed') > 0 .or. &
          index(line, 'Section - Roughness') > 0 .or. index(line, 'Section - Breach') > 0 .or. &
          index(line, 'Section - Pump Group') > 0) then
        sec = 0; cycle
      end if

      if (sec == 1 .and. len_trim(line) >= 24) then
        ! Junction block: 4 lines
        read(u, '(A)', iostat=ios_l) l2
        if (ios_l /= 0) exit
        read(u, '(A)', iostat=ios_l) l3
        if (ios_l /= 0) exit
        read(u, '(A)', iostat=ios_l) l4
        if (ios_l /= 0) exit
        if (n_junc_out < max_junc) then
          n_junc_out = n_junc_out + 1
          read(line, *, iostat=ios_l) t_flag, j_nup(n_junc_out), j_ndn(n_junc_out)
          do k = 1, min(5, max(1, j_nup(n_junc_out)))
            call read_i8_val(l2, 2*k - 1, j_up(k, n_junc_out), ok1)
          end do
          do k = 1, min(5, max(1, j_ndn(n_junc_out)))
            call read_i8_val(l3, 2*k - 1, j_dn(k, n_junc_out), ok1)
          end do
          j_len(:, n_junc_out) = 0.0_real64
          k = 0; ii = 1; n_obs = len_trim(l4)
          do while (ii <= n_obs .and. k < 18)
            do
              if (ii > n_obs) exit
              if (l4(ii:ii) /= ' ') exit
              ii = ii + 1
            end do
            if (ii > n_obs) exit
            fidx = ii
            do
              if (fidx > n_obs) exit
              if (l4(fidx:fidx) == ' ') exit
              fidx = fidx + 1
            end do
            k = k + 1
            read(l4(ii:fidx-1), *, iostat=ios_l) j_len(k, n_junc_out)
            if (ios_l /= 0) j_len(k, n_junc_out) = 0.0_real64
            ii = fidx
          end do
        end if
      else if (sec == 2 .and. len_trim(line) >= 40) then
        ! Reach Boundaries line: b1 b2 n1 n2 river b_sa_up b_sa_dn
        if (n_rch_out < max_rch) then
          n_rch_out = n_rch_out + 1
          b_sa_up = .false.; b_sa_dn = .false.
          c_riv = ' '
          if (len_trim(line) >= 56) c_riv = adjustl(line(41:56))
          read(line(1:32), *, iostat=ios_l) b1, b2, r1, r2
          if (ios_l /= 0) then; n_rch_out = n_rch_out - 1; cycle; end if
          if (len_trim(line) >= 65) then
            read(line(57:min(72, len(line))), *, iostat=ios_l) b_sa_up, b_sa_dn
          end if
          rch_n1(n_rch_out) = r1; rch_n2(n_rch_out) = r2; rch_riv(n_rch_out) = c_riv
          if (.not. b1) then
            read(u, '(A)', iostat=ios_l) l2
          end if
          if (.not. b2) then
            read(u, '(A)', iostat=ios_l) l2
            if (b_sa_dn .and. ios_l == 0) then
              read(l2, *, iostat=ios_l) sa_id
              if (ios_l == 0) rch_to_sa(n_rch_out) = sa_id
            end if
          end if
        end if
      else if (sec == 3 .and. len(line) >= 8 .and. line(1:2) == 'SA') then
        if (n_sa_out < max_sa .and. n_nodes_out < max_nodes) then
          n_sa_out = n_sa_out + 1
          if (len_trim(line) >= 65) sa_names(n_sa_out) = adjustl(line(65:min(80, len(line))))
          read(u, '(A)', iostat=ios_l) l2
          if (ios_l == 0 .and. len_trim(l2) > 0) then
            read(l2, *, iostat=ios_l) ii, k, ityp, np, t_flag
            if (ios_l == 0 .and. trim(adjustl(t_flag)) == 'T') sa_is_2d(n_sa_out) = .true.
          end if
          n_nodes_out = n_nodes_out + 1
          nd_nm(n_nodes_out) = sa_names(n_sa_out)
          nd_typ(n_nodes_out) = merge('2D Area         ', 'Storage Area    ', sa_is_2d(n_sa_out))
          nd_snet(n_nodes_out) = 8
        end if
      else if (sec == 4 .and. len(line) >= 8 .and. line(1:4) == 'Conn') then
        if (n_con_out < max_sa .and. n_nodes_out < max_nodes) then
          n_con_out = n_con_out + 1
          if (len_trim(line) >= 65) con_names(n_con_out) = adjustl(line(65:min(80, len(line))))
          n_nodes_out = n_nodes_out + 1
          nd_nm(n_nodes_out) = con_names(n_con_out)
          nd_typ(n_nodes_out) = 'SA Conn Sp Cuv  '
          nd_snet(n_nodes_out) = 9
        end if
      else if (sec == 6 .and. len(line) >= 8 .and. line(1:4) == 'Pump') then
        if (n_nodes_out < max_nodes) then
          n_nodes_out = n_nodes_out + 1
          if (len_trim(line) >= 65) nd_nm(n_nodes_out) = adjustl(line(65:min(80, len(line))))
          nd_typ(n_nodes_out) = 'Pump Station    '
          nd_snet(n_nodes_out) = 12
        end if
      else if (sec == 5 .and. len(line) >= 32 .and. line(1:4) == 'NODE') then
        read(line(5:8), *, iostat=ios_l) ityp
        if (ios_l /= 0) ityp = 0
        if (n_nodes_out < max_nodes) then
          n_nodes_out = n_nodes_out + 1
          node_idx = n_nodes_out
          x_riv_tmp = ' '
          do rch_idx = 1, n_rch_out
            if (node_idx >= rch_n1(rch_idx) .and. node_idx <= rch_n2(rch_idx)) then
              x_riv_tmp = rch_riv(rch_idx); exit
            end if
          end do
          nd_riv(node_idx) = x_riv_tmp
          nd_rch(node_idx) = adjustl(line(9:24))
          nd_rs(node_idx)  = adjustl(line(25:32))
          nd_snet(node_idx) = ityp
          select case (ityp)
            case (1); nd_typ(node_idx) = 'Cross Section   '
            case (2); nd_typ(node_idx) = 'Culvert         '
            case (3); nd_typ(node_idx) = 'Bridge          '
            case (5); nd_typ(node_idx) = 'Inline Struct   '
            case (6); nd_typ(node_idx) = 'Lateral Struct  '
            case default; nd_typ(node_idx) = 'Cross Section   '
          end select
        end if
        cur_xs = 0
        cur_struct_kind = ityp
        cur_struct_node = n_nodes_out
        if (ityp == 1 .and. n_xs_out < max_xs) then
          n_xs_out = n_xs_out + 1
          cur_xs = n_xs_out
          x_riv(cur_xs) = nd_riv(n_nodes_out)
          x_rch(cur_xs) = nd_rch(n_nodes_out)
          x_rs(cur_xs)  = nd_rs(n_nodes_out)
          call read_f8_val(line, 5, v1, ok1); if (ok1) x_ll(cur_xs) = v1
          call read_f8_val(line, 6, v1, ok1); if (ok1) x_lc(cur_xs) = v1
          call read_f8_val(line, 7, v1, ok1); if (ok1) x_lr(cur_xs) = v1
          ! Read SE count & points
          read(u, '(A)', iostat=ios_l) l2
          read(u, '(A)', iostat=ios_l) l3
          read(l3, *, iostat=ios_l) nse_x
          if (ios_l == 0 .and. nse_x > 0) then
            x_nse(cur_xs) = min(600, nse_x)
            nlines = (nse_x + 4) / 5
            np = 0
            do ii = 1, nlines
              read(u, '(A)', iostat=ios_l) l4
              if (ios_l /= 0) exit
              do fidx = 1, 5
                call read_f8_val(l4, 2*fidx - 1, v1, ok1)
                call read_f8_val(l4, 2*fidx,     v2, ok2)
                if (ok1 .and. ok2 .and. np < 600) then
                  np = np + 1
                  x_se_sta(np, cur_xs) = v1
                  x_se_elv(np, cur_xs) = v2
                end if
              end do
            end do
            x_nse(cur_xs) = np
          end if
        end if
      else if (sec == 5 .and. (cur_struct_kind == 2 .or. cur_struct_kind == 3 .or. cur_struct_kind == 5) .and. &
               index(line, '3.4E+38') > 0 .and. n_rcf_out < max_rcf) then
        read(u, '(A)', iostat=ios_l) l2
        if (ios_l /= 0) exit
        read(l2, *, iostat=ios_l) n_pts0, n_tw
        if (ios_l == 0 .and. n_pts0 > 0 .and. n_tw >= 0) then
          read(u, '(A)', iostat=ios_l) l3
          if (ios_l /= 0) exit
          n_rcf_out = n_rcf_out + 1
          rc_id = n_rcf_out
          rcf_node(rc_id) = cur_struct_node
          rcf_n_info(rc_id) = min(max_rc_info, 1 + n_tw)
          rc_off = 0
          rcf_info(1, 1, rc_id) = 0
          rcf_info(2, 1, rc_id) = n_pts0
          nlines = (n_pts0 + 4) / 5
          np = 0
          do ii = 1, nlines
            read(u, '(A)', iostat=ios_l) l4
            if (ios_l /= 0) exit
            do fidx = 1, 5
              call read_f16_val(l4, 2*fidx - 1, v1, ok1)
              call read_f16_val(l4, 2*fidx,     v2, ok2)
              if (ok1 .and. ok2 .and. np < n_pts0 .and. rc_off + np < max_rc_vals) then
                np = np + 1
                rcf_vals(1, rc_off + np, rc_id) = real(v2, c_float)
                rcf_vals(2, rc_off + np, rc_id) = real(v1, c_float)
              end if
            end do
          end do
          rc_off = rc_off + np
          do tw_i = 1, n_tw
            read(u, '(A)', iostat=ios_l) l3
            if (ios_l /= 0) exit
            read(l3(1:min(8, len(l3))), *, iostat=ios_l) n_pt
            if (ios_l /= 0 .or. n_pt <= 0) n_pt = 0
            if (1 + tw_i <= max_rc_info) then
              rcf_info(1, 1 + tw_i, rc_id) = rc_off
              rcf_info(2, 1 + tw_i, rc_id) = n_pt
            end if
            nlines = (n_pt + 4) / 5
            np = 0
            do ii = 1, nlines
              read(u, '(A)', iostat=ios_l) l4
              if (ios_l /= 0) exit
              do fidx = 1, 5
                call read_f16_val(l4, 2*fidx - 1, v1, ok1)
                call read_f16_val(l4, 2*fidx,     v2, ok2)
                if (ok1 .and. ok2 .and. np < n_pt .and. rc_off + np < max_rc_vals) then
                  np = np + 1
                  rcf_vals(1, rc_off + np, rc_id) = real(v2, c_float)
                  rcf_vals(2, rc_off + np, rc_id) = real(v1, c_float)
                end if
              end do
            end do
            rc_off = rc_off + np
          end do
          rcf_n_vals(rc_id) = rc_off
          cur_struct_kind = 0
        end if
      else if (sec == 5 .and. cur_xs > 0 .and. index(line, "Section - XS Manning's/Roughness Data") > 0) then
        read(u, '(A)', iostat=ios_l) line
        if (ios_l /= 0) exit
        read(line, *, iostat=ios_l) nman_x
        if (ios_l /= 0) nman_x = 0
        if (nman_x > 0) then
          nlines = (nman_x * 2 + 9) / 10
          np = 0
          do ii = 1, nlines
            read(u, '(A)', iostat=ios_l) l2
            if (ios_l /= 0) exit
            do fidx = 1, 5
              call read_f8_val(l2, 2*fidx - 1, v1, ok1)
              call read_f8_val(l2, 2*fidx,     v2, ok2)
              if (ok1 .and. ok2 .and. np < 32) then
                np = np + 1
                x_mn_sta(np, cur_xs) = v1
                x_mn_val(np, cur_xs) = v2
              end if
            end do
          end do
          x_nmn(cur_xs) = merge(np, -1, np == nman_x)
        end if
        ! Levee station/elevation pairs occupy fields 1-4, followed by
        ! their enable flags and the two bank stations.
        read(u, '(A)', iostat=ios_l) line
        if (ios_l /= 0) exit
        call read_f8_val(line, 7,  v1, ok1); if (ok1) x_lb(cur_xs) = v1
        call read_f8_val(line, 8,  v1, ok1); if (ok1) x_rb(cur_xs) = v1
        call read_f8_val(line, 11, v1, ok1); if (ok1) x_ct(cur_xs) = v1
        call read_f8_val(line, 12, v1, ok1); if (ok1) x_ex(cur_xs) = v1
        x_lev_lon(cur_xs) = adjustl(line(33:40)) == 'T'
        x_lev_ron(cur_xs) = adjustl(line(41:48)) == 'T'
        if (x_lev_lon(cur_xs)) then
          call read_f8_val(line, 1, x_lev_lsta(cur_xs), ok1)
          call read_f8_val(line, 2, x_lev_lel(cur_xs), ok2)
          if (.not. (ok1 .and. ok2)) error stop 'Invalid left levee station or elevation'
        end if
        if (x_lev_ron(cur_xs)) then
          call read_f8_val(line, 3, x_lev_rsta(cur_xs), ok1)
          call read_f8_val(line, 4, x_lev_rel(cur_xs), ok2)
          if (.not. (ok1 .and. ok2)) error stop 'Invalid right levee station or elevation'
        end if
        ! Obstruction count line
        read(u, '(A)', iostat=ios_l) line
        if (ios_l /= 0) exit
        n_obs = 0
        read(line, *, iostat=ios_l) n_obs
        if (ios_l == 0 .and. n_obs > 0) then
          do ii = 1, n_obs
            read(u, '(A)', iostat=ios_l) l2
          end do
        end if
        ! Ineff / Pilot flag line
        read(u, '(A)', iostat=ios_l) line
        if (ios_l /= 0) exit
        n_in_b = 0; f_p = 'F'
        read(line, *, iostat=ios_l) n_in_b, f_p
        if (trim(adjustl(f_p)) == 'T') x_pilot(cur_xs) = .true.
        if (n_in_b > 0) then
          np = 0
          do ii = 1, n_in_b
            read(u, '(A)', iostat=ios_l) l2
            if (ios_l /= 0) exit
            call read_f8_val(l2, 1, v1, ok1)
            call read_f8_val(l2, 2, v2, ok2)
            if (.not. (ok1 .and. ok2)) cycle
            call read_f8_val(l2, 3, z0_v, ok1)
            f_l = adjustl(l2(25:32))
            if (ok1 .and. np < 16) then
              np = np + 1
              x_in_l(np, cur_xs) = v1
              x_in_r(np, cur_xs) = v2
              x_in_el(np, cur_xs) = z0_v
              x_in_perm(np, cur_xs) = merge(1, 0, trim(adjustl(f_l)) == 'T')
            end if
          end do
          x_nin(cur_xs) = np
        end if
        ! If Pilot=T, read FD slice line before HTab
        if (x_pilot(cur_xs)) then
          read(u, '(A)', iostat=ios_l) line
          if (ios_l == 0) read(line, *, iostat=ios_l) x_nl(cur_xs), x_nc(cur_xs), x_nr(cur_xs)
        end if
        ! HTab line: z0, dz, cnt
        read(u, '(A)', iostat=ios_l) line
        read(line, *, iostat=ios_l) z0_v, dz_v, cnt_v
        if (ios_l == 0 .and. cnt_v > 0 .and. dz_v > 0.0_real64) then
          x_z0(cur_xs) = z0_v
          x_dz(cur_xs) = dz_v
          x_cnt(cur_xs) = cnt_v
        end if
        ! Flow Distribution slices (Wait: in .xNN FD nl nc nr is on L45 only on some files; check line lengths in build if needed)
        cur_xs = 0
      end if
    end do
    close(u)
  end subroutine parse_xnn_all

  !> Collect sorted station breakpoints within [x_a, x_b] from Manning's n
  !> changes, active ineffective flow boxes, and active left/right levees.
  subroutine build_panel_breaks(xs, x_a, x_b, wse, brk, nb, dedup_mann)
    type(gp_xs_t), intent(in) :: xs
    real(real64), intent(in) :: x_a, x_b, wse
    real(real64), intent(out) :: brk(64)
    integer, intent(out) :: nb
    logical, intent(in), optional :: dedup_mann
    integer :: m, i, nm_eff
    real(real64) :: tmp, m_sta(64), m_n(64)
    logical :: do_dedup, same_sta

    do_dedup = .false.
    if (present(dedup_mann)) do_dedup = dedup_mann
    nb = 2
    brk(1) = x_a; brk(2) = x_b
    if (do_dedup) then
      ! Collapse zero-width #Mann stations (keep last n at same station) before deduplicating equal n
      nm_eff = 0
      do m = 1, min(xs%n_mann, 64)
        same_sta = .false.
        if (nm_eff > 0) then
          if (abs(xs%mann_sta(m) - m_sta(nm_eff)) <= 1.0e-9_real64) same_sta = .true.
        end if
        if (same_sta) then
          m_n(nm_eff) = xs%mann_n(m)
        else
          nm_eff = nm_eff + 1
          m_sta(nm_eff) = xs%mann_sta(m)
          m_n(nm_eff) = xs%mann_n(m)
        end if
      end do
      if (nm_eff >= 1) then
        if (m_sta(1) > x_a + 1.0e-9_real64 .and. m_sta(1) < x_b - 1.0e-9_real64) then
          if (nb < 64) then; nb = nb + 1; brk(nb) = m_sta(1); end if
        end if
      end if
      do m = 2, nm_eff
        if (abs(m_n(m) - m_n(m - 1)) <= 1.0e-12_real64) cycle
        if (m_sta(m) > x_a + 1.0e-9_real64 .and. m_sta(m) < x_b - 1.0e-9_real64) then
          if (nb < 64) then; nb = nb + 1; brk(nb) = m_sta(m); end if
        end if
      end do
    else
      do m = 1, xs%n_mann
        if (xs%mann_sta(m) > x_a + 1.0e-9_real64 .and. xs%mann_sta(m) < x_b - 1.0e-9_real64) then
          if (nb < 64) then; nb = nb + 1; brk(nb) = xs%mann_sta(m); end if
        end if
      end do
    end if
    do m = 1, xs%n_ineff
      if (xs%ineff(m)%is_perm .or. wse <= xs%ineff(m)%trig_el) then
        if (xs%ineff(m)%sta_l > x_a + 1.0e-9_real64 .and. xs%ineff(m)%sta_l < x_b - 1.0e-9_real64) then
          if (nb < 64) then; nb = nb + 1; brk(nb) = xs%ineff(m)%sta_l; end if
        end if
        if (xs%ineff(m)%sta_r > x_a + 1.0e-9_real64 .and. xs%ineff(m)%sta_r < x_b - 1.0e-9_real64) then
          if (nb < 64) then; nb = nb + 1; brk(nb) = xs%ineff(m)%sta_r; end if
        end if
      end if
    end do
    if (xs%levee_l_on .and. wse <= xs%levee_l_el) then
      if (xs%levee_l_sta > x_a + 1.0e-9_real64 .and. xs%levee_l_sta < x_b - 1.0e-9_real64) then
        if (nb < 64) then; nb = nb + 1; brk(nb) = xs%levee_l_sta; end if
      end if
    end if
    if (xs%levee_r_on .and. wse <= xs%levee_r_el) then
      if (xs%levee_r_sta > x_a + 1.0e-9_real64 .and. xs%levee_r_sta < x_b - 1.0e-9_real64) then
        if (nb < 64) then; nb = nb + 1; brk(nb) = xs%levee_r_sta; end if
      end if
    end if
    do i = 1, nb - 1
      do m = i + 1, nb
        if (brk(m) < brk(i)) then
          tmp = brk(i); brk(i) = brk(m); brk(m) = tmp
        end if
      end do
    end do
  end subroutine build_panel_breaks

  subroutine flush_pkt_acc(a_pkt, p_pkt, w_pkt, n_val, kn, a_s, p_s, w_s, k_s, pn_acc)
    real(real64), intent(inout) :: a_pkt, p_pkt, w_pkt, a_s, p_s, w_s, k_s, pn_acc
    real(real64), intent(in) :: n_val, kn
    real(real64) :: k_pkt

    if (a_pkt > 1.0e-14_real64 .and. p_pkt > 1.0e-14_real64 .and. n_val > 0.0_real64) then
      k_pkt = (kn / n_val) * a_pkt * ((a_pkt / p_pkt) ** (2.0_real64 / 3.0_real64))
      k_s = k_s + k_pkt
      pn_acc = pn_acc + k_pkt * n_val
    end if
    a_s = a_s + a_pkt; p_s = p_s + p_pkt; w_s = w_s + w_pkt
    a_pkt = 0.0_real64; p_pkt = 0.0_real64; w_pkt = 0.0_real64
  end subroutine flush_pkt_acc

  subroutine push_split_last(da, dp, dw, n_val, kn, cur_n, has_cur_n, pkt_closed, &
      a_pkt, p_pkt, w_pkt, a_cur, p_cur, w_cur, a_s, p_s, w_s, k_s, pn_acc)
    real(real64), intent(in) :: da, dp, dw, n_val, kn
    real(real64), intent(inout) :: cur_n, a_pkt, p_pkt, w_pkt, a_cur, p_cur, w_cur
    real(real64), intent(inout) :: a_s, p_s, w_s, k_s, pn_acc
    logical, intent(inout) :: has_cur_n, pkt_closed

    if (has_cur_n .and. abs(n_val - cur_n) > 1.0e-12_real64) then
      a_pkt = a_pkt + a_cur; p_pkt = p_pkt + p_cur; w_pkt = w_pkt + w_cur
      a_cur = 0.0_real64; p_cur = 0.0_real64; w_cur = 0.0_real64
      call flush_pkt_acc(a_pkt, p_pkt, w_pkt, cur_n, kn, a_s, p_s, w_s, k_s, pn_acc)
      pkt_closed = .false.
    else if (pkt_closed) then
      a_pkt = a_pkt + a_cur; p_pkt = p_pkt + p_cur; w_pkt = w_pkt + w_cur
      a_cur = 0.0_real64; p_cur = 0.0_real64; w_cur = 0.0_real64
      pkt_closed = .false.
    end if
    has_cur_n = .true.; cur_n = n_val
    a_cur = a_cur + da; p_cur = p_cur + dp; w_cur = w_cur + dw
  end subroutine push_split_last

  !> Integrate wetted area, wetted perimeter, top width, and Manning conveyance
  !> over cross-section slice [x_a, x_b] at water surface elevation `wse`.
  subroutine eval_slice_props(xs, x_a, x_b, wse, a_s, p_s, w_s, k_s, pn_s, split_dry, &
      dedup_mann, split_last_wet)
    type(gp_xs_t), intent(in) :: xs
    real(real64), intent(in) :: x_a, x_b, wse
    real(real64), intent(out) :: a_s, p_s, w_s, k_s
    real(real64), intent(out), optional :: pn_s
    logical, intent(in), optional :: split_dry, dedup_mann, split_last_wet
    real(real64) :: brk(64), xa, xb, x1, y1, x2, y2, ta, tb, ya, yb
    real(real64) :: xmid, w_pkt, a_pkt, p_pkt, w_cur, a_cur, p_cur, n_val, cur_n, kn, perm_f, pn_acc
    real(real64) :: da, dp, dw, d1, d2
    logical :: lev_b, tineff_b, do_split, do_dedup, do_split_last, has_cur_n, pkt_closed
    integer :: nb, i, p, lo_i, hi_i, mid_i, i_cur
    real(c_float) :: mann_stations(xs%n_mann)

    a_s = 0.0_real64; p_s = 0.0_real64; w_s = 0.0_real64; k_s = 0.0_real64; pn_acc = 0.0_real64
    if (present(pn_s)) pn_s = 0.0_real64
    do_split = .true.
    if (present(split_dry)) do_split = split_dry
    do_dedup = .false.
    if (present(dedup_mann)) do_dedup = dedup_mann
    do_split_last = .false.
    if (present(split_last_wet)) do_split_last = split_last_wet
    if (x_b <= x_a + 1.0e-12_real64 .or. xs%npts < 2) return
    kn = merge(GP_KN_SI, GP_KN_US, xs%unit_sys == GP_UNIT_SI)

    if (xs%n_mann > 0) mann_stations = real(xs%mann_sta, c_float)
    call build_panel_breaks(xs, x_a, x_b, wse, brk, nb, dedup_mann=do_dedup)

    ! Binary search first segment index whose right endpoint reaches x_a - 1e-9
    lo_i = 1
    hi_i = xs%npts - 1
    do while (lo_i < hi_i)
      mid_i = (lo_i + hi_i) / 2
      if (xs%sta(mid_i + 1) < x_a - 1.0e-9_real64) then
        lo_i = mid_i + 1
      else
        hi_i = mid_i
      end if
    end do
    i_cur = lo_i

    a_pkt = 0.0_real64; p_pkt = 0.0_real64; w_pkt = 0.0_real64
    a_cur = 0.0_real64; p_cur = 0.0_real64; w_cur = 0.0_real64
    has_cur_n = .false.; cur_n = 0.0_real64; pkt_closed = .false.

    do p = 1, nb - 1
      if (brk(p + 1) <= brk(p) + 1.0e-12_real64) cycle
      do while (i_cur < xs%npts - 1)
        if (xs%sta(i_cur + 1) >= brk(p) - 1.0e-9_real64) exit
        i_cur = i_cur + 1
      end do
      xmid = 0.5_real64 * (brk(p) + brk(p + 1))
      call get_panel_state(xs, xmid, wse, lev_b, tineff_b, perm_f)
      if (lev_b .or. tineff_b) cycle
      n_val = panel_manning_n(xs, mann_stations, brk(p), xmid, wse)

      if (.not. do_split_last) then
        a_pkt = 0.0_real64; p_pkt = 0.0_real64; w_pkt = 0.0_real64
      end if
      if (brk(p) <= xs%sta(1) + 1.0e-9_real64 .and. wse > max(xs%elev(1), perm_f)) then
        dp = wse - max(xs%elev(1), perm_f)
        if (do_split_last) then
          call push_split_last(0.0_real64, dp, 0.0_real64, n_val, kn, cur_n, has_cur_n, pkt_closed, &
              a_pkt, p_pkt, w_pkt, a_cur, p_cur, w_cur, a_s, p_s, w_s, k_s, pn_acc)
        else
          p_pkt = p_pkt + dp
        end if
      end if
      do i = i_cur, xs%npts - 1
        x1 = xs%sta(i)
        if (x1 > brk(p + 1) + 1.0e-9_real64) exit
        y1 = xs%elev(i)
        x2 = xs%sta(i + 1); y2 = xs%elev(i + 1)
        ! Grazing interior peaks within 1e-4 above WSE with wet terrain on both sides stay wet
        if (i > 1 .and. y1 > wse .and. y1 <= wse + 1.0e-4_real64) then
          if (xs%elev(i - 1) < wse .and. y2 < wse) y1 = wse
        end if
        if (i + 1 < xs%npts .and. y2 > wse .and. y2 <= wse + 1.0e-4_real64) then
          if (y1 < wse .and. xs%elev(i + 2) < wse) y2 = wse
        end if
        if (x2 <= x1 + 1.0e-12_real64) then
          if ((abs(x1 - brk(p)) <= 1.0e-9_real64 .and. x1 < brk(p + 1) - 1.0e-9_real64 .and. y2 < y1) .or. &
              (abs(x1 - brk(p + 1)) <= 1.0e-9_real64 .and. x1 > brk(p) + 1.0e-9_real64 .and. y2 > y1) .or. &
              (x1 > brk(p) + 1.0e-9_real64 .and. x1 < brk(p + 1) - 1.0e-9_real64)) then
            if (y2 < y1 .and. max(y1, perm_f) >= wse) then
              if (do_split) then
                call flush_pkt_acc(a_pkt, p_pkt, w_pkt, n_val, kn, a_s, p_s, w_s, k_s, pn_acc)
              else if (do_split_last .and. (a_cur > 0.0_real64 .or. p_cur > 0.0_real64 .or. w_cur > 0.0_real64)) then
                pkt_closed = .true.
              end if
            end if
            if (wse > min(y1, y2)) then
              dp = max(0.0_real64, min(wse, max(y1, y2)) - max(min(y1, y2), perm_f))
              if (dp > 0.0_real64) then
                if (do_split_last) then
                  call push_split_last(0.0_real64, dp, 0.0_real64, n_val, kn, cur_n, has_cur_n, pkt_closed, &
                      a_pkt, p_pkt, w_pkt, a_cur, p_cur, w_cur, a_s, p_s, w_s, k_s, pn_acc)
                else
                  p_pkt = p_pkt + dp
                end if
              end if
            end if
            if (y2 > y1 .and. max(y2, perm_f) >= wse) then
              if (do_split) then
                call flush_pkt_acc(a_pkt, p_pkt, w_pkt, n_val, kn, a_s, p_s, w_s, k_s, pn_acc)
              else if (do_split_last .and. (a_cur > 0.0_real64 .or. p_cur > 0.0_real64 .or. w_cur > 0.0_real64)) then
                pkt_closed = .true.
              end if
            end if
          end if
          cycle
        end if
        if (brk(p + 1) <= x1 .or. brk(p) >= x2) cycle
        xa = max(x1, brk(p))
        xb = min(x2, brk(p + 1))
        if (xb <= xa + 1.0e-12_real64) cycle
        ta = (xa - x1) / (x2 - x1)
        tb = (xb - x1) / (x2 - x1)
        ya = max(y1 + ta * (y2 - y1), perm_f)
        yb = max(y1 + tb * (y2 - y1), perm_f)
        d1 = wse - ya; d2 = wse - yb
        if (d1 <= 0.0_real64 .and. d2 <= 0.0_real64) then
          if (d1 < 0.0_real64 .or. d2 < 0.0_real64) then
            if (do_split) then
              call flush_pkt_acc(a_pkt, p_pkt, w_pkt, n_val, kn, a_s, p_s, w_s, k_s, pn_acc)
            else if (do_split_last) then
              if (a_cur > 0.0_real64 .or. p_cur > 0.0_real64 .or. w_cur > 0.0_real64) pkt_closed = .true.
            end if
          end if
          cycle
        end if
        if (d1 <= 0.0_real64 .and. d2 > 0.0_real64) then
          if (d1 < 0.0_real64) then
            if (do_split) then
              call flush_pkt_acc(a_pkt, p_pkt, w_pkt, n_val, kn, a_s, p_s, w_s, k_s, pn_acc)
            else if (do_split_last) then
              if (a_cur > 0.0_real64 .or. p_cur > 0.0_real64 .or. w_cur > 0.0_real64) pkt_closed = .true.
            end if
          end if
        end if
        da = 0.0_real64; dp = 0.0_real64; dw = 0.0_real64
        call seg_wet(xa, ya, xb, yb, wse, dw, da, dp)
        if (do_split_last) then
          if (da > 0.0_real64 .or. dp > 0.0_real64 .or. dw > 0.0_real64) then
            call push_split_last(da, dp, dw, n_val, kn, cur_n, has_cur_n, pkt_closed, &
                a_pkt, p_pkt, w_pkt, a_cur, p_cur, w_cur, a_s, p_s, w_s, k_s, pn_acc)
          end if
        else
          a_pkt = a_pkt + da; p_pkt = p_pkt + dp; w_pkt = w_pkt + dw
        end if
        if (d1 > 0.0_real64 .and. d2 <= 0.0_real64) then
          if (d2 < 0.0_real64) then
            if (do_split) then
              call flush_pkt_acc(a_pkt, p_pkt, w_pkt, n_val, kn, a_s, p_s, w_s, k_s, pn_acc)
            else if (do_split_last) then
              if (a_cur > 0.0_real64 .or. p_cur > 0.0_real64 .or. w_cur > 0.0_real64) pkt_closed = .true.
            end if
          end if
        end if
      end do
      if (brk(p + 1) >= xs%sta(xs%npts) - 1.0e-9_real64 .and. wse > max(xs%elev(xs%npts), perm_f)) then
        dp = wse - max(xs%elev(xs%npts), perm_f)
        if (do_split_last) then
          call push_split_last(0.0_real64, dp, 0.0_real64, n_val, kn, cur_n, has_cur_n, pkt_closed, &
              a_pkt, p_pkt, w_pkt, a_cur, p_cur, w_cur, a_s, p_s, w_s, k_s, pn_acc)
        else
          p_pkt = p_pkt + dp
        end if
      end if
      if (.not. do_split_last) then
        call flush_pkt_acc(a_pkt, p_pkt, w_pkt, n_val, kn, a_s, p_s, w_s, k_s, pn_acc)
      end if
    end do
    if (do_split_last .and. has_cur_n) then
      call flush_pkt_acc(a_pkt, p_pkt, w_pkt, cur_n, kn, a_s, p_s, w_s, k_s, pn_acc)
      call flush_pkt_acc(a_cur, p_cur, w_cur, cur_n, kn, a_s, p_s, w_s, k_s, pn_acc)
    end if
    if (present(pn_s)) pn_s = pn_acc
  end subroutine eval_slice_props

  function panel_manning_n(xs, stations, xleft, xmid, wse) result(n_val)
    type(gp_xs_t), intent(in) :: xs
    real(c_float), intent(in) :: stations(xs%n_mann)
    real(real64), intent(in) :: xleft, xmid, wse
    real(real64) :: n_val
    real(c_float) :: station
    integer(c_int32_t) :: idx

    if (xs%n_mann == 0) then
      n_val = xs%n_ch
      if (xmid < xs%lb_sta) n_val = xs%n_lob
      if (xmid > xs%rb_sta) n_val = xs%n_rob
      return
    end if

    ! An exact break selects the first entry at that station. When the left
    ! endpoint is dry, the water starts inside the panel past any coincident bank.
    station = real(xleft, c_float)
    if (abs(xleft - xs%sta(1)) <= 1.0e-9_real64 .and. xs%elev(1) > wse) station = real(xmid, c_float)
    idx = 1
    do while (idx < xs%n_mann)
      if (stations(idx) >= station .or. stations(idx+1) > station) exit
      idx = idx + 1
    end do
    n_val = xs%mann_n(idx)
  end function panel_manning_n

  !> Resolve levee and temporary blockage and the permanent ineffective floor.
  subroutine get_panel_state(xs, xmid, wse, lev_b, tineff_b, perm_f)
    type(gp_xs_t), intent(in) :: xs
    real(real64), intent(in) :: xmid, wse
    real(real64), intent(out) :: perm_f
    logical, intent(out) :: lev_b, tineff_b
    integer :: m

    lev_b = .false.
    if (xs%levee_l_on .and. xmid < xs%levee_l_sta .and. wse <= xs%levee_l_el) lev_b = .true.
    if (xs%levee_r_on .and. xmid > xs%levee_r_sta .and. wse <= xs%levee_r_el) lev_b = .true.
    tineff_b = .false.
    perm_f = -1.0e30_real64
    do m = 1, xs%n_ineff
      if (xmid >= xs%ineff(m)%sta_l .and. xmid <= xs%ineff(m)%sta_r) then
        if (xs%ineff(m)%is_perm) then
          perm_f = max(perm_f, xs%ineff(m)%trig_el)
        else if (wse <= xs%ineff(m)%trig_el) then
          tineff_b = .true.
        end if
      end if
    end do
  end subroutine get_panel_state

  !> Accumulate top width, wetted area, and wetted perimeter for one linear
  !> cross-section segment (x1, y1)-(x2, y2) clipped at water surface `wse`.
  subroutine seg_wet(x1, y1, x2, y2, wse, w_acc, a_acc, p_acc)
    real(real64), intent(in) :: x1, y1, x2, y2, wse
    real(real64), intent(inout) :: w_acc, a_acc, p_acc
    real(real64) :: dx, dy, t, xint, d1, d2
    dx = x2 - x1; dy = y2 - y1
    d1 = wse - y1; d2 = wse - y2
    if (d1 <= 0.0_real64 .and. d2 <= 0.0_real64) return
    if (d1 >= 0.0_real64 .and. d2 >= 0.0_real64) then
      w_acc = w_acc + dx
      a_acc = a_acc + 0.5_real64 * (d1 + d2) * dx
      p_acc = p_acc + sqrt(dx*dx + dy*dy)
    else if (d1 > 0.0_real64) then
      t = d1 / (y2 - y1)
      xint = x1 + t * dx
      w_acc = w_acc + (xint - x1)
      a_acc = a_acc + 0.5_real64 * d1 * (xint - x1)
      p_acc = p_acc + sqrt((xint - x1)**2 + (wse - y1)**2)
    else
      t = (wse - y1) / (y2 - y1)
      xint = x1 + t * dx
      w_acc = w_acc + (x2 - xint)
      a_acc = a_acc + 0.5_real64 * d2 * (x2 - xint)
      p_acc = p_acc + sqrt((x2 - xint)**2 + (wse - y2)**2)
    end if
  end subroutine seg_wet

  !> Fast area + top-width only integration over [x_a, x_b] (used for Cell/Junction volume tables).
  subroutine eval_slice_aw(xs, x_a, x_b, wse, a_s, w_s)
    type(gp_xs_t), intent(in) :: xs
    real(real64), intent(in) :: x_a, x_b, wse
    real(real64), intent(out) :: a_s, w_s
    real(real64) :: xa, xb, x1, y1, x2, y2, ta, tb, ya, yb, d1, d2, dx, t, xint
    real(real64) :: eff_l, eff_r
    integer :: lo_i, hi_i, mid_i, i

    a_s = 0.0_real64; w_s = 0.0_real64
    if (x_b <= x_a + 1.0e-12_real64 .or. xs%npts < 2) return
    eff_l = x_a
    eff_r = x_b
    if (xs%levee_l_on .and. wse <= xs%levee_l_el) eff_l = max(eff_l, xs%levee_l_sta)
    if (xs%levee_r_on .and. wse <= xs%levee_r_el) eff_r = min(eff_r, xs%levee_r_sta)
    if (eff_r <= eff_l + 1.0e-12_real64) return

    lo_i = 1
    hi_i = xs%npts - 1
    do while (lo_i < hi_i)
      mid_i = (lo_i + hi_i) / 2
      if (xs%sta(mid_i + 1) < eff_l) then
        lo_i = mid_i + 1
      else
        hi_i = mid_i
      end if
    end do

    do i = lo_i, xs%npts - 1
      x1 = xs%sta(i)
      if (x1 >= eff_r) exit
      x2 = xs%sta(i + 1)
      if (x2 <= x1 + 1.0e-12_real64 .or. x2 <= eff_l) cycle
      y1 = xs%elev(i); y2 = xs%elev(i + 1)
      if (i > 1 .and. y1 > wse .and. y1 <= wse + 1.0e-4_real64) then
        if (xs%elev(i - 1) < wse .and. y2 < wse) y1 = wse
      end if
      if (i + 1 < xs%npts .and. y2 > wse .and. y2 <= wse + 1.0e-4_real64) then
        if (y1 < wse .and. xs%elev(i + 2) < wse) y2 = wse
      end if
      xa = max(x1, eff_l)
      xb = min(x2, eff_r)
      if (xb <= xa + 1.0e-12_real64) cycle
      ta = (xa - x1) / (x2 - x1)
      tb = (xb - x1) / (x2 - x1)
      ya = y1 + ta * (y2 - y1)
      yb = y1 + tb * (y2 - y1)
      d1 = wse - ya; d2 = wse - yb
      if (d1 <= 0.0_real64 .and. d2 <= 0.0_real64) cycle
      dx = xb - xa
      if (d1 >= 0.0_real64 .and. d2 >= 0.0_real64) then
        w_s = w_s + dx
        a_s = a_s + 0.5_real64 * (d1 + d2) * dx
      else if (d1 > 0.0_real64) then
        t = d1 / (yb - ya)
        xint = xa + t * dx
        w_s = w_s + (xint - xa)
        a_s = a_s + 0.5_real64 * d1 * (xint - xa)
      else
        t = (wse - ya) / (yb - ya)
        xint = xa + t * dx
        w_s = w_s + (xb - xint)
        a_s = a_s + 0.5_real64 * d2 * (xb - xint)
      end if
    end do
  end subroutine eval_slice_aw

  !> Compute minimum and maximum wetted stations [s_min, s_max] at stage `wse`,
  !> excluding panels blocked by active levees or ineffective flow areas.
  subroutine wetted_span(xs, wse, s_min, s_max)
    type(gp_xs_t), intent(in) :: xs
    real(real64), intent(in) :: wse
    real(real64), intent(out) :: s_min, s_max
    real(real64) :: brk(64), xa, xb, x1, y1, x2, y2, ta, tb, ya, yb
    real(real64) :: xmid, perm_f, t, xint
    integer :: nb, p, i, i_cur
    logical :: found, lev_b, tineff_b

    found = .false.; s_min = 0.0_real64; s_max = 0.0_real64
    if (xs%npts < 2) return
    call build_panel_breaks(xs, xs%sta(1), xs%sta(xs%npts), wse, brk, nb)
    i_cur = 1
    do p = 1, nb - 1
      if (brk(p + 1) <= brk(p) + 1.0e-12_real64) cycle
      do while (i_cur < xs%npts - 1)
        if (xs%sta(i_cur + 1) >= brk(p)) exit
        i_cur = i_cur + 1
      end do
      xmid = 0.5_real64 * (brk(p) + brk(p + 1))
      call get_panel_state(xs, xmid, wse, lev_b, tineff_b, perm_f)
      if (lev_b .or. tineff_b) cycle
      do i = i_cur, xs%npts - 1
        x1 = xs%sta(i)
        if (x1 >= brk(p + 1)) exit
        y1 = xs%elev(i)
        x2 = xs%sta(i + 1); y2 = xs%elev(i + 1)
        if (x2 <= x1 + 1.0e-12_real64) cycle
        if (brk(p + 1) <= x1 .or. brk(p) >= x2) cycle
        xa = max(x1, brk(p))
        xb = min(x2, brk(p + 1))
        if (xb <= xa + 1.0e-12_real64) cycle
        ta = (xa - x1) / (x2 - x1)
        tb = (xb - x1) / (x2 - x1)
        ya = max(y1 + ta * (y2 - y1), perm_f)
        yb = max(y1 + tb * (y2 - y1), perm_f)
        if (ya < wse .or. yb < wse) then
          if (ya < wse .and. yb < wse) then
            if (.not. found) then; s_min = xa; found = .true.; end if
            s_max = xb
          else if (ya < wse) then
            t = (wse - ya) / (yb - ya)
            xint = xa + t * (xb - xa)
            if (.not. found) then; s_min = xa; found = .true.; end if
            s_max = xint
          else
            t = (wse - ya) / (yb - ya)
            xint = xa + t * (xb - xa)
            if (.not. found) then; s_min = xint; found = .true.; end if
            s_max = xb
          end if
        end if
      end do
    end do
  end subroutine wetted_span

  subroutine run_1d_preprocess(fid_in, xpath, unit_sys_in, is_si_in, chk2d_in)
    integer(c_int64_t), intent(in) :: fid_in
    character(len=*), intent(in) :: xpath
    integer(c_int32_t), intent(in) :: unit_sys_in, is_si_in, chk2d_in

    integer, parameter :: MAX_N = 2048, MAX_X = 512, MAX_SA = 64, MAX_R = 64, MAX_J = 32
    integer, parameter :: MAX_RCF = 32, MAX_RC_INFO = 256, MAX_RC_VALS = 8192
    integer :: x_nsa, x_ncon, x_nnodes, x_nxs, x_nrch, x_njunc, x_nrcf
    integer, allocatable :: x_rcf_node(:), x_rcf_ninfo(:), x_rcf_info(:,:,:), x_rcf_nvals(:)
    real(c_float), allocatable :: x_rcf_vals(:,:,:)
    integer(c_int32_t) :: n_h5_st
    integer(c_int32_t), allocatable :: st_snn(:)
    character(len=16), allocatable :: st_type(:), st_ustype(:), st_dstype(:)
    character(len=64), allocatable :: st_grp(:)
    character(len=32), allocatable :: st_ussa(:), st_dssa(:)
    character(len=16), allocatable :: x_sa_nm(:), x_con_nm(:), x_nd_riv(:), x_nd_rch(:), x_nd_nm(:), x_nd_typ(:)
    character(len=8), allocatable :: x_nd_rs(:)
    integer(c_int32_t), allocatable :: x_nd_snet(:)
    logical, allocatable :: x_sa_is2d(:)
    character(len=16), allocatable :: x_xs_riv(:), x_xs_rch(:), x_rch_riv(:)
    character(len=8), allocatable :: x_xs_rs(:)
    real(real64), allocatable :: x_ll(:), x_lc(:), x_lr(:), x_lb(:), x_rb(:), x_ct(:), x_ex(:), x_z0(:), x_dz(:)
    integer, allocatable :: x_cnt(:), x_nl(:), x_nc(:), x_nr(:), x_nse(:), x_nmn(:), x_nin(:), x_in_perm(:,:)
    logical, allocatable :: x_pilot(:), x_lev_lon(:), x_lev_ron(:)
    real(real64), allocatable :: x_se_sta(:,:), x_se_elv(:,:), x_mn_sta(:,:), x_mn_val(:,:)
    real(real64), allocatable :: x_in_l(:,:), x_in_r(:,:), x_in_el(:,:)
    real(real64), allocatable :: x_lev_lsta(:), x_lev_lel(:), x_lev_rsta(:), x_lev_rel(:)
    integer, allocatable :: x_rch_n1(:), x_rch_n2(:), x_rch_tosa(:)
    integer, allocatable :: x_j_nup(:), x_j_ndn(:), x_j_up(:,:), x_j_dn(:,:)
    real(real64), allocatable :: x_j_len(:,:)

    logical :: has_h5_xs, any_pilot
    integer(c_int32_t) :: n_xs_in, n_se_rows, n_mn_rows, n_in_rows, n_sa_rows, d1
    character(len=16), allocatable :: xs_riv(:), xs_rch(:), xs_nm(:), sa_nm(:)
    character(len=8), allocatable :: xs_rs(:)
    real(c_float), allocatable :: len_l(:), len_c(:), len_r(:), lb(:), rb(:), contr(:), expan(:)
    real(c_float), allocatable :: hp_z0(:), hp_dz(:)
    integer(c_int32_t), allocatable :: hp_cnt(:), hp_lob(:), hp_ch(:), hp_rob(:)
    integer(c_int32_t), allocatable :: se_info(:,:), mn_info(:,:), in_info(:,:)
    real(c_float), allocatable :: se_vals(:,:), mn_vals(:,:)
    real(c_float), allocatable :: in_l(:), in_r(:), in_el(:)
    integer(c_int32_t), allocatable :: in_perm(:)
    logical, allocatable :: lev_l_on(:), lev_r_on(:), xs_has_pilot(:)
    real(real64), allocatable :: lev_l_sta(:), lev_l_el(:), lev_r_sta(:), lev_r_el(:)
    real(real64), allocatable :: xs_z_pilot(:), tmp_inl(:), tmp_inr(:)

    type(gp_xs_t) :: xs_eff
    type(gp_xs_t), allocatable :: xs_tot_all(:)
    real(real64) :: a_el, a_ec, a_er, a_tl, a_tc, a_tr, p_el, p_ec, p_er, w_el, w_ec, w_er
    real(real64) :: w_tl, w_tc, w_tr, k_el, k_ec, k_er, k_tl, k_tc, k_tr, p_tl, p_tc, p_tr
    real(real64) :: pn_l, pn_c, pn_r
    real(real64) :: a_tot_e, k_tot_e, alpha_v, beta_v, num_a, num_b
    real(real64) :: min_el, max_el, z0, dz, wse, kn, gamma_w, x_a, x_b, a_s, p_s, w_s, k_s
    real(real64) :: a_ec_s, p_ec_s, w_ec_s, k_ec_s
    real(real64) :: sum_kl, sum_kc, sum_kr, x_mid, ratio_reg, k_adj, area_cutoff
    real(real64), allocatable :: a_ec_arr(:), p_ec_arr(:), k_ec_arr(:)
    real(real64) :: k_tot, smin, smax, c_area, dz_c, vol_acc
    real(real64) :: unit_scale, z_ob, big_sent, z_min_c, z_top_c, sta_qd(24), vol_j
    integer :: i, h, h2, r, s, k, cnt, cnt_ht, n_fd, nb_slices, nl, nc, nr, tot_xs_rows, tot_fd_rows, tot_cell_rows
    integer :: n_cells, n_nodes, n_rch, rc2, j0, c_idx, p_idx, ncols_fd, n_fd_sta_cols, max_slices, extra_fd
    integer :: nibc, nnrc, nrow_sky, n_sa_1d, n_nsac_con, jj, rr, iu_xs, id_xs, tot_jc_rows, n_j_rows, sa_id, last_wet_s
    integer, allocatable :: xnn_to_h5(:), rch_icsu(:), rch_icsd(:), nsac(:), nsacon(:)
    integer(c_int32_t), allocatable :: xsec_info(:,:), fd_info(:,:), cell_info(:,:), jcell_info(:,:)
    real(c_float), allocatable :: xsec_val(:,:), fd_sta(:,:), fd_ws(:,:)
    real(c_float), allocatable :: fd_area(:,:), fd_conv(:,:), fd_sf(:,:), fd_vf(:,:), fd_tw(:,:), fd_wp(:,:)
    real(c_float), allocatable :: cell_val(:,:), jcell_val(:,:)
    real(c_float), allocatable :: xp_elv(:), xp_zstrt(:), xp_zinc(:), xp_zmn(:), xp_pe(:), xp_pw(:)
    real(c_float), allocatable :: xp_slgch(:), xp_slgv(:), xp_topp(:), xp_zob(:)
    integer(c_int32_t), allocatable :: xp_mft(:), xp_mst(:)
    character(len=16), allocatable :: nd_riv(:), nd_rch(:), nd_nm(:), nd_typ(:)
    character(len=8), allocatable :: nd_rs(:)
    integer(c_int32_t), allocatable :: nd_snet(:), node2ics(:), ics2node(:), node2ibc(:), node2nrc(:)
    integer(c_int32_t), allocatable :: ibc_i1(:), ibc_ix(:), ibc_typ(:), ibc_n1(:), ibc_n2(:), ibc_nls(:)
    integer(c_int32_t), allocatable :: ibc_hc(:), ibc_nd(:), ibc_nt(:), ibc_tp(:)
    character(len=64), allocatable :: ibc_ap(:), ibc_bp(:), ibc_nm(:)
    character(len=16), allocatable :: ibc_ct(:)
    character(kind=c_char), allocatable :: cbuf_ap(:), cbuf_bp(:), cbuf_ct(:), cbuf_nm(:)
    integer, allocatable :: sk_cols_cur(:), sk_cols_prev(:), sk_icsp_buf(:), sk_icidx_buf(:), sk_tmp(:)
    integer :: n_cur_c, n_prev_c, n_sp, n_pat, rr2, a_r, b_r, hi_r, lo_r, n_sp_tot, n_icidx_tot, zero_arr(1)
    integer(c_int32_t), allocatable :: rc_iust(:), rc_idst(:), rc_nnuc(:), rc_nndc(:)
    integer(c_int32_t), allocatable :: rc_iruc(:,:), rc_irdc(:,:), rc_nuc(:,:), rc_ndc(:,:)
    real(c_float), allocatable :: rc_qsu(:,:), rc_qsd(:,:)
    integer(c_int32_t), allocatable :: sk_icsprw(:), sk_idia(:), sk_ihigh(:), sk_ileft(:), sk_iright(:)
    integer(c_int32_t), allocatable :: sk_irowz(:), sk_irowzsa(:)
    integer(c_int32_t), allocatable :: xsec_top_cnt(:)
    real(real64), allocatable :: xsec_max_el(:)
    integer, allocatable :: sa_last_xs(:), lat_from_xs(:), lat_to_sa(:), conn_sa(:,:)
    real(c_float) :: zf, dzf, z_max_eff
    real(real64) :: z1_se, z2_se, top_htab_u, top_htab_d, span_c
    integer :: n_steps_c, r_hit, n_lat_edges, n_con_edges, st_m, from_sa, to_sa, any_conn9, ap_w, bp_w, nm_w
    real(real64) :: j_ll_u(5), j_lc_u(5), j_lr_u(5), j_ll_d(5), j_lc_d(5), j_lr_d(5)
    real(real64) :: half_l, half_c, half_r, top_b
    integer :: nup_j, ndn_j, jb
    real(c_float) :: elv_pick
    character(len=64) :: tbl_name
    character(len=256) :: tbl_path
    integer(c_int32_t), allocatable :: tbl_info(:,:)
    real(c_float), allocatable :: tbl_vals(:,:)
    logical :: b_ok, any_2d_sa

    kn = merge(GP_KN_SI, GP_KN_US, unit_sys_in == GP_UNIT_SI)
    gamma_w = merge(9800.0_real64, 62.4_real64, unit_sys_in == GP_UNIT_SI)
    unit_scale = merge(0.3048_real64, 1.0_real64, is_si_in /= 0)
    big_sent = 3.39999995e38_real64
    tot_jc_rows = 0

    allocate(x_sa_nm(MAX_SA), x_con_nm(MAX_SA), x_sa_is2d(MAX_SA))
    allocate(x_nd_riv(MAX_N), x_nd_rch(MAX_N), x_nd_rs(MAX_N), x_nd_nm(MAX_N), x_nd_typ(MAX_N), x_nd_snet(MAX_N))
    allocate(x_xs_riv(MAX_X), x_xs_rch(MAX_X), x_xs_rs(MAX_X))
    allocate(x_ll(MAX_X), x_lc(MAX_X), x_lr(MAX_X), x_lb(MAX_X), x_rb(MAX_X), x_ct(MAX_X), x_ex(MAX_X))
    allocate(x_z0(MAX_X), x_dz(MAX_X), x_cnt(MAX_X), x_nl(MAX_X), x_nc(MAX_X), x_nr(MAX_X), x_pilot(MAX_X))
    allocate(x_nse(MAX_X), x_se_sta(600, MAX_X), x_se_elv(600, MAX_X))
    allocate(x_nmn(MAX_X), x_mn_sta(32, MAX_X), x_mn_val(32, MAX_X))
    allocate(x_nin(MAX_X), x_in_l(16, MAX_X), x_in_r(16, MAX_X), x_in_el(16, MAX_X), x_in_perm(16, MAX_X))
    allocate(x_lev_lon(MAX_X), x_lev_ron(MAX_X), x_lev_lsta(MAX_X), x_lev_lel(MAX_X), x_lev_rsta(MAX_X), x_lev_rel(MAX_X))
    allocate(x_rch_n1(MAX_R), x_rch_n2(MAX_R), x_rch_riv(MAX_R), x_rch_tosa(MAX_R))
    allocate(x_j_nup(MAX_J), x_j_ndn(MAX_J), x_j_up(5, MAX_J), x_j_dn(5, MAX_J), x_j_len(18, MAX_J))
    allocate(x_rcf_node(MAX_RCF), x_rcf_ninfo(MAX_RCF), x_rcf_info(2, MAX_RC_INFO, MAX_RCF), x_rcf_nvals(MAX_RCF))
    allocate(x_rcf_vals(2, MAX_RC_VALS, MAX_RCF))
    allocate(st_snn(64), st_type(64), st_grp(64), st_ustype(64), st_dstype(64), st_ussa(64), st_dssa(64))
    n_h5_st = 0; st_snn = 0; st_type = ' '; st_grp = ' '; st_ustype = ' '; st_dstype = ' '; st_ussa = ' '; st_dssa = ' '
    rc2 = gp_h5_read_struct_info(fid_in, 64_c_int32_t, n_h5_st, st_snn, st_type, st_grp, &
        st_ustype, st_dstype, st_ussa, st_dssa)

    call parse_xnn_all(xpath, MAX_N, MAX_X, MAX_SA, MAX_R, MAX_J, MAX_RCF, MAX_RC_INFO, MAX_RC_VALS, &
        x_nsa, x_sa_nm, x_sa_is2d, x_ncon, x_con_nm, &
        x_nnodes, x_nd_riv, x_nd_rch, x_nd_rs, x_nd_nm, x_nd_typ, x_nd_snet, &
        x_nxs, x_xs_riv, x_xs_rch, x_xs_rs, x_ll, x_lc, x_lr, x_lb, x_rb, x_ct, x_ex, &
        x_z0, x_dz, x_cnt, x_nl, x_nc, x_nr, x_pilot, &
        x_nse, x_se_sta, x_se_elv, x_nmn, x_mn_sta, x_mn_val, &
        x_nin, x_in_l, x_in_r, x_in_el, x_in_perm, &
        x_lev_lon, x_lev_lsta, x_lev_lel, x_lev_ron, x_lev_rsta, x_lev_rel, &
        x_nrch, x_rch_n1, x_rch_n2, x_rch_riv, x_rch_tosa, &
        x_njunc, x_j_nup, x_j_ndn, x_j_up, x_j_dn, x_j_len, &
        x_nrcf, x_rcf_node, x_rcf_ninfo, x_rcf_info, x_rcf_nvals, x_rcf_vals)

    n_xs_in = 0
    rc2 = gp_h5_dset_dims(fid_in, cstr('Geometry/Cross Sections/Attributes'), n_xs_in, d1)
    has_h5_xs = (rc2 == 0 .and. n_xs_in > 0)
    if (.not. has_h5_xs) n_xs_in = int(x_nxs, c_int32_t)

    if (n_xs_in <= 0) then
      call run_missing_structure_htabs(fid_in, is_si_in, MAX_X, 0, x_xs_riv, x_xs_rch, x_xs_rs, &
          x_nse, x_se_sta, x_se_elv, x_mn_sta, x_mn_val, x_nmn, 0, x_rcf_node, x_ct, x_ex, x_lc, &
              x_nin, x_in_l, x_in_r, x_in_el, x_in_perm, x_lb, x_rb)
      write(*, '(A)') 'NOTE: No 1D cross sections found.'
      return
    end if

    allocate(xs_riv(n_xs_in), xs_rch(n_xs_in), xs_rs(n_xs_in), xs_nm(n_xs_in))
    allocate(len_l(n_xs_in), len_c(n_xs_in), len_r(n_xs_in), lb(n_xs_in), rb(n_xs_in))
    allocate(contr(n_xs_in), expan(n_xs_in), hp_z0(n_xs_in), hp_dz(n_xs_in))
    allocate(hp_cnt(n_xs_in), hp_lob(n_xs_in), hp_ch(n_xs_in), hp_rob(n_xs_in))
    allocate(se_info(2, n_xs_in), mn_info(2, n_xs_in), in_info(2, n_xs_in))
    allocate(lev_l_on(n_xs_in), lev_r_on(n_xs_in), lev_l_sta(n_xs_in), lev_l_el(n_xs_in))
    allocate(lev_r_sta(n_xs_in), lev_r_el(n_xs_in), xs_has_pilot(n_xs_in), xs_z_pilot(n_xs_in))
    allocate(xnn_to_h5(n_xs_in))

    se_info = 0; mn_info = 0; in_info = 0
    lev_l_on = .false.; lev_r_on = .false.
    lev_l_sta = 0.0_real64; lev_l_el = 0.0_real64; lev_r_sta = 0.0_real64; lev_r_el = 0.0_real64
    xs_has_pilot = .false.; xs_z_pilot = 0.0_real64

    if (has_h5_xs) then
      rc2 = gp_h5_read_xs_attrs(fid_in, n_xs_in, xs_riv, xs_rch, xs_rs, xs_nm, &
          len_l, len_c, len_r, lb, rb, contr, expan, hp_cnt, hp_z0, hp_dz, hp_lob, hp_ch, hp_rob)
      n_se_rows = 0; n_mn_rows = 0; n_in_rows = 0; n_sa_rows = 0
      rc2 = gp_h5_dset_dims(fid_in, cstr('Geometry/Cross Sections/Station Elevation Values'), n_se_rows, d1)
      rc2 = gp_h5_dset_dims(fid_in, cstr("Geometry/Cross Sections/Manning's n Values"), n_mn_rows, d1)
      rc2 = gp_h5_dset_dims(fid_in, cstr('Geometry/Cross Sections/Ineffective Blocks'), n_in_rows, d1)
      rc2 = gp_h5_dset_dims(fid_in, cstr('Geometry/Storage Areas/Attributes'), n_sa_rows, d1)

      allocate(se_vals(2, max(1, n_se_rows)), mn_vals(2, max(1, n_mn_rows + sum(max(0, x_nmn)))))
      rc2 = gp_h5_read_i32(fid_in, cstr('Geometry/Cross Sections/Station Elevation Info'), se_info)
      rc2 = gp_h5_read_f32(fid_in, cstr('Geometry/Cross Sections/Station Elevation Values'), se_vals)
      rc2 = gp_h5_read_i32(fid_in, cstr("Geometry/Cross Sections/Manning's n Info"), mn_info)
      if (any(mn_info < 0) .or. any(mn_info(1,:) > n_mn_rows - mn_info(2,:))) then
        error stop 'Invalid Manning table offsets'
      end if
      rc2 = gp_h5_read_f32(fid_in, cstr("Geometry/Cross Sections/Manning's n Values"), mn_vals)
      if (rc2 /= 0 .and. any(mn_info(2,:) > 0)) error stop 'Cannot read Manning table'
      if (n_in_rows > 0) then
        rc2 = gp_h5_read_i32(fid_in, cstr('Geometry/Cross Sections/Ineffective Info'), in_info)
        allocate(in_l(n_in_rows), in_r(n_in_rows), in_el(n_in_rows), in_perm(n_in_rows))
        rc2 = gp_h5_read_ineff_blocks(fid_in, n_in_rows, in_l, in_r, in_el, in_perm)
      end if

      ! Map .xNN XS order to HDF5 XS index & transfer .xNN HTAB/levees/pilot
      xnn_to_h5 = 0
      k = n_mn_rows
      do i = 1, min(int(n_xs_in), x_nxs)
        do h = 1, n_xs_in
          if (all(xnn_to_h5 /= h) .and. &
              trim(adjustl(xs_riv(h))) == trim(adjustl(x_xs_riv(i))) .and. &
              trim(adjustl(xs_rch(h))) == trim(adjustl(x_xs_rch(i))) .and. &
              trim(adjustl(xs_rs(h)))  == trim(adjustl(x_xs_rs(i)))) then
            xnn_to_h5(i) = h
            ! The workfile holds the active roughness breaks. Geometry HDFs
            ! can retain blank entries and superseded zero-width panels.
            s = x_nmn(i)
            if (s > 0 .and. all(ieee_is_finite(x_mn_sta(:s,i))) .and. &
                all(ieee_is_finite(x_mn_val(:s,i))) .and. all(x_mn_val(:s,i) > 0.0_real64)) then
              mn_info(:,h) = [k, s]
              mn_vals(1,k+1:k+s) = real(x_mn_sta(:s,i) * unit_scale, c_float)
              mn_vals(2,k+1:k+s) = real(x_mn_val(:s,i), c_float)
              k = k + s
            end if
            exit
          end if
        end do
      end do
      do i = 1, n_xs_in
        if (xnn_to_h5(i) == 0) then
          do h = 1, n_xs_in
            if (all(xnn_to_h5 /= h)) then; xnn_to_h5(i) = h; exit; end if
          end do
        end if
      end do
      do i = 1, min(int(n_xs_in), x_nxs)
        h = xnn_to_h5(i)
        xs_has_pilot(i) = x_pilot(i)
        if (hp_dz(h) <= 0.0_c_float .and. x_dz(i) > 0.0_real64) then
          hp_z0(h)  = real(x_z0(i) * unit_scale, c_float)
          hp_dz(h)  = real(x_dz(i) * unit_scale, c_float)
          hp_cnt(h) = int(x_cnt(i), c_int32_t)
        end if
      end do
    else
      ! Pure .xNN fallback (e.g., 2D Only decks without /Geometry/Cross Sections/Attributes)
      n_sa_rows = int(x_nsa, c_int32_t)
      n_se_rows = 0; n_mn_rows = 0; n_in_rows = 0
      do i = 1, n_xs_in
        if (x_nmn(i) < 0) error stop 'Incomplete cross-section roughness table'
        xnn_to_h5(i) = i
        n_se_rows = n_se_rows + x_nse(i)
        n_mn_rows = n_mn_rows + max(1, x_nmn(i))
      end do
      allocate(se_vals(2, max(1, n_se_rows)), mn_vals(2, max(1, n_mn_rows)))
      p_idx = 0; k = 0
      do i = 1, n_xs_in
        xs_riv(i) = x_xs_riv(i); xs_rch(i) = x_xs_rch(i); xs_rs(i) = x_xs_rs(i); xs_nm(i) = '                '
        len_l(i) = real(x_ll(i) * unit_scale, c_float)
        len_c(i) = real(x_lc(i) * unit_scale, c_float)
        len_r(i) = real(x_lr(i) * unit_scale, c_float)
        lb(i)    = real(x_lb(i) * unit_scale, c_float)
        rb(i)    = real(x_rb(i) * unit_scale, c_float)
        contr(i) = real(x_ct(i), c_float); expan(i) = real(x_ex(i), c_float)
        hp_z0(i) = real(x_z0(i) * unit_scale, c_float)
        hp_dz(i) = real(x_dz(i) * unit_scale, c_float)
        hp_cnt(i) = int(x_cnt(i), c_int32_t)
        hp_lob(i) = int(x_nl(i), c_int32_t); hp_ch(i) = int(x_nc(i), c_int32_t); hp_rob(i) = int(x_nr(i), c_int32_t)
        xs_has_pilot(i) = x_pilot(i)

        se_info(1, i) = p_idx; se_info(2, i) = x_nse(i)
        do s = 1, x_nse(i)
          p_idx = p_idx + 1
          se_vals(1, p_idx) = real(x_se_sta(s, i) * unit_scale, c_float)
          se_vals(2, p_idx) = real(x_se_elv(s, i) * unit_scale, c_float)
        end do
        mn_info(1, i) = k; mn_info(2, i) = max(1, x_nmn(i))
        if (x_nmn(i) > 0) then
          do s = 1, x_nmn(i)
            k = k + 1
            mn_vals(1, k) = real(x_mn_sta(s, i) * unit_scale, c_float)
            mn_vals(2, k) = real(x_mn_val(s, i), c_float)
          end do
        else
          k = k + 1; mn_vals(1, k) = 0.0_c_float; mn_vals(2, k) = 0.03_c_float
        end if
      end do
    end if

    ! Older HDFs may contain cross sections but omit the ineffective blocks.
    if (.not. allocated(in_l)) then
      n_in_rows = max(1, sum(x_nin))
      allocate(in_l(n_in_rows), in_r(n_in_rows), in_el(n_in_rows), in_perm(n_in_rows))
      r = 0
      do i = 1, min(int(n_xs_in), x_nxs)
        h = xnn_to_h5(i)
        in_info(:,h) = [r, x_nin(i)]
        do s = 1, x_nin(i)
          r = r + 1
          in_l(r)  = real(x_in_l(s, i) * unit_scale, c_float)
          in_r(r)  = real(x_in_r(s, i) * unit_scale, c_float)
          in_el(r) = real(x_in_el(s, i) * unit_scale, c_float)
          in_perm(r) = int(x_in_perm(s, i), c_int32_t)
        end do
      end do
    end if

    ! Match the precision of the station/elevation table at coincident points.
    do i = 1, min(int(n_xs_in), x_nxs)
      h = xnn_to_h5(i)
      lev_l_on(h) = x_lev_lon(i)
      lev_l_sta(h) = real(x_lev_lsta(i) * unit_scale, c_float)
      lev_l_el(h) = real(x_lev_lel(i) * unit_scale, c_float)
      lev_r_on(h) = x_lev_ron(i)
      lev_r_sta(h) = real(x_lev_rsta(i) * unit_scale, c_float)
      lev_r_el(h) = real(x_lev_rel(i) * unit_scale, c_float)
    end do

    ! First pass: counts, FD stations (via Q_D_STA), and XSEC Properties
    allocate(xsec_info(3, n_xs_in), fd_info(3, n_xs_in), fd_sta(24, n_xs_in))
    allocate(xsec_top_cnt(n_xs_in), xsec_max_el(n_xs_in))
    allocate(xp_elv(n_xs_in), xp_zstrt(n_xs_in), xp_zinc(n_xs_in), xp_zmn(n_xs_in))
    allocate(xp_pe(n_xs_in), xp_pw(n_xs_in), xp_slgch(n_xs_in), xp_slgv(n_xs_in))
    allocate(xp_topp(n_xs_in), xp_zob(n_xs_in), xp_mft(n_xs_in), xp_mst(n_xs_in))
    xsec_info = 0; fd_info = 0; fd_sta = 0.0_c_float
    xsec_top_cnt = 0; xsec_max_el = 0.0_real64
    xp_pe = real(big_sent * unit_scale, c_float); xp_pw = 0.0_c_float; xp_mft = 0; xp_mst = 0

    tot_xs_rows = 0; tot_fd_rows = 0; max_slices = 1; any_pilot = .false.
    do i = 1, n_xs_in
      h = xnn_to_h5(i)
      k = se_info(2, h); j0 = se_info(1, h)
      if (k > 0) then
        min_el = minval(real(se_vals(2, j0+1:j0+k), real64))
        max_el = maxval(real(se_vals(2, j0+1:j0+k), real64))
      else
        min_el = 0.0_real64; max_el = 10.0_real64 * unit_scale
      end if
      xsec_max_el(i) = max_el
      dz = real(hp_dz(h), real64)
      if (dz <= 1.0e-6_real64) dz = max(0.5_real64 * unit_scale, (max_el - min_el) / 20.0_real64)
      z0 = real(hp_z0(h), real64)
      if (hp_dz(h) <= 1.0e-6_real64) z0 = min_el + 0.5_real64 * dz

      zf = real(z0, c_float)
      dzf = real(dz, c_float)
      cnt_ht = 0
      if (has_h5_xs) then
        z_max_eff = zf + real(max(2, int(hp_cnt(h))), c_float) * dzf
        do
          if (zf > z_max_eff .or. cnt_ht >= 2000) exit
          cnt_ht = cnt_ht + 1
          zf = real(zf + dzf, c_float)
        end do
      else
        do
          if (zf >= real(max_el, c_float) - 1.0e-5_c_float .or. cnt_ht >= 2000) exit
          cnt_ht = cnt_ht + 1
          zf = real(zf + dzf, c_float)
        end do
      end if
      cnt_ht = max(2, cnt_ht)

      if (xs_has_pilot(i)) then
        any_pilot = .true.
        xs_z_pilot(i) = min_el + 0.01_real64 * unit_scale
        n_fd = cnt_ht + 1
        cnt = n_fd + 1
      else
        n_fd = cnt_ht
        cnt = n_fd + 1
      end if
      xsec_top_cnt(i) = cnt_ht

      xsec_info(1, i) = tot_xs_rows
      xsec_info(2, i) = cnt
      xsec_info(3, i) = 0
      tot_xs_rows = tot_xs_rows + cnt

      if (hp_lob(h) + hp_ch(h) + hp_rob(h) <= 0) then
        nb_slices = 1
        fd_sta(1, i) = se_vals(1, j0 + 1)
        fd_sta(2, i) = se_vals(1, j0 + k)
      else
        nl = max(1, int(hp_lob(h))); nc = max(1, int(hp_ch(h))); nr = max(1, int(hp_rob(h)))
        allocate(tmp_inl(max(1, in_info(2, h))), tmp_inr(max(1, in_info(2, h))))
        do s = 1, in_info(2, h)
          tmp_inl(s) = real(in_l(in_info(1, h) + s), real64)
          tmp_inr(s) = real(in_r(in_info(1, h) + s), real64)
        end do
        call compute_qd_stations(real(se_vals(1, j0+1), real64), real(lb(h), real64), &
            real(rb(h), real64), real(se_vals(1, j0+k), real64), nl, nc, nr, &
            int(in_info(2, h)), tmp_inl, tmp_inr, &
            lev_l_on(h), lev_l_sta(h), lev_r_on(h), lev_r_sta(h), nb_slices, sta_qd)
        deallocate(tmp_inl, tmp_inr)
        if (nb_slices <= 0) then
          nb_slices = 1
          fd_sta(1, i) = se_vals(1, j0 + 1)
          fd_sta(2, i) = se_vals(1, j0 + k)
        else
          fd_sta(1:nb_slices+1, i) = real(sta_qd(1:nb_slices+1), c_float)
        end if
      end if
      max_slices = max(max_slices, nb_slices)
      fd_info(1, i) = tot_fd_rows
      fd_info(2, i) = n_fd
      fd_info(3, i) = nb_slices
      tot_fd_rows = tot_fd_rows + n_fd

      xp_zstrt(i) = real(z0, c_float)
      xp_zinc(i)  = real(dz, c_float)
      xp_slgch(i) = len_c(h)
      xp_slgv(i)  = 0.5_c_float * (len_l(h) + len_r(h))
      if (xs_has_pilot(i)) then
        xp_zmn(i)  = real(min_el, c_float)
        xp_topp(i) = real(xs_z_pilot(i), c_float)
      else
        xp_zmn(i)  = real(min_el + 0.01_real64 * unit_scale, c_float)
        xp_topp(i) = real(big_sent * unit_scale, c_float)
      end if

      z_ob = big_sent * unit_scale
      do s = 1, k - 1
        x_a = real(se_vals(1, j0 + s), real64)
        x_b = real(se_vals(1, j0 + s + 1), real64)
        z1_se = real(se_vals(2, j0 + s), real64)
        z2_se = real(se_vals(2, j0 + s + 1), real64)
        if ((x_a < real(lb(h), real64) - 1.0e-6_real64 .and. x_b <= real(lb(h), real64) + 1.0e-6_real64) .or. &
            (x_a >= real(rb(h), real64) - 1.0e-6_real64 .and. x_b > real(rb(h), real64) + 1.0e-6_real64)) then
          z_ob = min(z_ob, z1_se, z2_se)
        end if
      end do
      xp_zob(i) = real(z_ob, c_float)
      xp_elv(i) = real(z0, c_float)
    end do

    ncols_fd = merge(4, 23, chk2d_in /= 0 .and. max_slices <= 1)
    n_fd_sta_cols = merge(5, 24, ncols_fd == 4)
    extra_fd = 1

    allocate(xsec_val(23, max(1, tot_xs_rows)))
    allocate(fd_ws(3, max(1, tot_fd_rows + extra_fd)))
    allocate(fd_area(ncols_fd, max(1, tot_fd_rows + extra_fd)), fd_conv(ncols_fd, max(1, tot_fd_rows + extra_fd)))
    allocate(fd_sf(ncols_fd, max(1, tot_fd_rows + extra_fd)), fd_vf(ncols_fd, max(1, tot_fd_rows + extra_fd)))
    allocate(fd_tw(ncols_fd, max(1, tot_fd_rows + extra_fd)), fd_wp(ncols_fd, max(1, tot_fd_rows + extra_fd)))
    xsec_val = 0.0_c_float
    fd_ws = 0.0_c_float; fd_area = 0.0_c_float; fd_conv = 0.0_c_float
    fd_sf = 0.0_c_float; fd_vf = 0.0_c_float; fd_tw = 0.0_c_float; fd_wp = 0.0_c_float

    ! Second pass: populate XSEC Value and Flow Distribution
    allocate(xs_tot_all(n_xs_in))
    allocate(a_ec_arr(max(1, ncols_fd)), p_ec_arr(max(1, ncols_fd)), k_ec_arr(max(1, ncols_fd)))
    area_cutoff = 0.001_real64 * unit_scale * unit_scale
    do i = 1, n_xs_in
      h = xnn_to_h5(i)
      call build_xs_pair(h, unit_sys_in, se_info, se_vals, mn_info, mn_vals, in_info, in_l, in_r, in_el, in_perm, &
          lb(h), rb(h), lev_l_on(h), lev_l_sta(h), lev_l_el(h), lev_r_on(h), lev_r_sta(h), lev_r_el(h), &
          hp_lob(h), hp_ch(h), hp_rob(h), xs_eff, xs_tot_all(i))

      min_el = minval(xs_eff%elev(1:xs_eff%npts))
      z0 = real(xp_zstrt(i), real64)
      dz = real(xp_zinc(i), real64)
      n_fd = fd_info(2, i)
      nb_slices = fd_info(3, i)

      ! Row 0 at min_el
      r = xsec_info(1, i) + 1
      xsec_val(1, r) = real(min_el, c_float)
      xsec_val(21, r) = 1.0_c_float
      xsec_val(23, r) = 1.0_c_float

      zf = real(z0, c_float)
      dzf = real(dz, c_float)
      do k = 1, n_fd
        if (xs_has_pilot(i)) then
          if (k == 1) then
            wse = xs_z_pilot(i)
          else
            wse = real(zf, real64)
            zf = real(zf + dzf, c_float)
          end if
        else
          wse = real(zf, real64)
          zf = real(zf + dzf, c_float)
        end if

        call eval_slice_props(xs_eff, xs_eff%sta(1), xs_eff%lb_sta, wse, a_el, p_el, w_el, k_el, pn_l, .true.)
        call eval_slice_props(xs_eff, xs_eff%lb_sta, xs_eff%rb_sta, wse, a_ec, p_ec, w_ec, k_ec, pn_c, .false.)
        call eval_slice_props(xs_eff, xs_eff%rb_sta, xs_eff%sta(xs_eff%npts), wse, a_er, p_er, w_er, k_er, pn_r, .true.)
        if (xs_eff%n_ineff == 0) then
          a_tl = a_el; p_tl = p_el; w_tl = w_el; k_tl = k_el
          a_tc = a_ec; p_tc = p_ec; w_tc = w_ec; k_tc = k_ec
          a_tr = a_er; p_tr = p_er; w_tr = w_er; k_tr = k_er
        else
          call eval_slice_props(xs_tot_all(i), xs_tot_all(i)%sta(1), xs_tot_all(i)%lb_sta, wse, a_tl, p_tl, w_tl, k_tl)
          call eval_slice_props(xs_tot_all(i), xs_tot_all(i)%lb_sta, xs_tot_all(i)%rb_sta, wse, a_tc, p_tc, w_tc, k_tc, &
              split_dry=.false.)
          call eval_slice_props(xs_tot_all(i), xs_tot_all(i)%rb_sta, xs_tot_all(i)%sta(xs_tot_all(i)%npts), &
              wse, a_tr, p_tr, w_tr, k_tr)
        end if
        r = xsec_info(1, i) + 1 + k
        ! Preserve total effective top width and pre-cutoff storage area before subarea cutoff zeroes tiny regions
        if (is_si_in == 0) then
          xsec_val(22, r) = real((a_tl - a_el) + (a_tc - a_ec) + (a_tr - a_er), c_float)
        end if
        if (a_el < area_cutoff) then
          a_el = 0.0_real64; p_el = 0.0_real64; k_el = 0.0_real64; pn_l = 0.0_real64
        end if
        if (a_ec < area_cutoff) then
          a_ec = 0.0_real64; p_ec = 0.0_real64; k_ec = 0.0_real64; pn_c = 0.0_real64
        end if
        if (a_er < area_cutoff) then
          a_er = 0.0_real64; p_er = 0.0_real64; k_er = 0.0_real64; pn_r = 0.0_real64
        end if

        a_tot_e = a_el + a_ec + a_er
        k_tot_e = k_el + k_ec + k_er
        if (k > 1 .and. a_tot_e > 1.0e-12_real64 .and. k_tot_e > 1.0e-12_real64) then
          num_a = 0.0_real64; num_b = 0.0_real64
          if (a_el > 1.0e-12_real64 .and. k_el > 1.0e-12_real64) then
            num_a = num_a + (k_el**3) / (a_el**2); num_b = num_b + (k_el**2) / a_el
          end if
          if (a_ec > 1.0e-12_real64 .and. k_ec > 1.0e-12_real64) then
            num_a = num_a + (k_ec**3) / (a_ec**2); num_b = num_b + (k_ec**2) / a_ec
          end if
          if (a_er > 1.0e-12_real64 .and. k_er > 1.0e-12_real64) then
            num_a = num_a + (k_er**3) / (a_er**2); num_b = num_b + (k_er**2) / a_er
          end if
          alpha_v = (a_tot_e**2) * num_a / (k_tot_e**3)
          beta_v  = a_tot_e * num_b / (k_tot_e**2)
        else
          alpha_v = 1.0_real64; beta_v = 1.0_real64
        end if

        if (xs_has_pilot(i)) then
          xsec_val(1, r) = real(z0 + real(k - 1, real64) * dz, c_float)
        else
          xsec_val(1, r) = real(wse, c_float)
        end if
        xsec_val(2, r)  = real(a_el, c_float); xsec_val(3, r)  = real(a_ec, c_float); xsec_val(4, r)  = real(a_er, c_float)
        xsec_val(5, r)  = real(a_tl, c_float); xsec_val(6, r)  = real(a_tc, c_float); xsec_val(7, r)  = real(a_tr, c_float)
        xsec_val(8, r)  = real(k_el, c_float); xsec_val(9, r)  = real(k_ec, c_float); xsec_val(10, r) = real(k_er, c_float)
        xsec_val(11, r) = real(p_el, c_float); xsec_val(12, r) = real(p_ec, c_float); xsec_val(13, r) = real(p_er, c_float)
        if (k_el > 0.01_real64) then
          xsec_val(14, r) = real(pn_l / k_el, c_float)
        else
          xsec_val(14, r) = real(pn_l, c_float)
        end if
        if (k_ec > 0.01_real64) then
          xsec_val(15, r) = real(pn_c / k_ec, c_float)
        else
          xsec_val(15, r) = real(pn_c, c_float)
        end if
        if (k_er > 0.01_real64) then
          xsec_val(16, r) = real(pn_r / k_er, c_float)
        else
          xsec_val(16, r) = real(pn_r, c_float)
        end if
        xsec_val(17, r) = real(w_el + w_ec + w_er, c_float)
        xsec_val(18, r) = real(w_tl, c_float); xsec_val(19, r) = real(w_tc, c_float); xsec_val(20, r) = real(w_tr, c_float)
        xsec_val(21, r) = real(alpha_v, c_float)
        if (is_si_in /= 0) then
          ! Match HEC-RAS 7.0.2 SI unit scaling of column 22 (ft^2/m^2 factor) from column 19
          xsec_val(22, r) = xsec_val(19, r) * real(0.3048_real64 * 0.3048_real64, c_float)
        end if
        xsec_val(23, r) = real(beta_v, c_float)

        j0 = fd_info(1, i) + k
        call wetted_span(xs_eff, wse, smin, smax)
        fd_ws(1, j0) = real(wse, c_float)
        fd_ws(2, j0) = real(smin, c_float)
        fd_ws(3, j0) = real(smax, c_float)
        k_tot = k_tot_e
        sum_kl = 0.0_real64; sum_kc = 0.0_real64; sum_kr = 0.0_real64
        last_wet_s = 0
        do s = 1, min(ncols_fd, nb_slices)
          x_a = real(fd_sta(s, i), real64); x_b = real(fd_sta(s + 1, i), real64)
          if (xs_eff%n_ineff == 0) then
            call eval_slice_props(xs_eff, x_a, x_b, wse, a_ec_s, p_ec_s, w_ec_s, k_ec_s, &
                split_dry=.false., dedup_mann=.true.)
            a_s = a_ec_s; p_s = p_ec_s; w_s = w_ec_s
          else
            call eval_slice_props(xs_tot_all(i), x_a, x_b, wse, a_s, p_s, w_s, k_s, &
                split_dry=.false., dedup_mann=.true.)
            call eval_slice_props(xs_eff, x_a, x_b, wse, a_ec_s, p_ec_s, w_ec_s, k_ec_s, &
                split_dry=.false., dedup_mann=.true.)
          end if
          if (a_s < area_cutoff) then
            a_s = 0.0_real64; p_s = 0.0_real64; w_s = 0.0_real64
          end if
          fd_area(s, j0) = real(a_s, c_float)
          fd_tw(s, j0)   = real(w_s, c_float); fd_wp(s, j0)   = real(p_s, c_float)
          if (a_ec_s < area_cutoff) then
            a_ec_s = 0.0_real64; p_ec_s = 0.0_real64; w_ec_s = 0.0_real64; k_ec_s = 0.0_real64
          else
            last_wet_s = s
          end if
          a_ec_arr(s) = a_ec_s; p_ec_arr(s) = p_ec_s; k_ec_arr(s) = k_ec_s
          fd_conv(s, j0) = real(k_ec_s, c_float)
          x_mid = 0.5_real64 * (x_a + x_b)
          if (x_mid <= xs_eff%lb_sta) then
            sum_kl = sum_kl + k_ec_s
          else if (x_mid <= xs_eff%rb_sta) then
            sum_kc = sum_kc + k_ec_s
          else
            sum_kr = sum_kr + k_ec_s
          end if
        end do
        ! Q_DISTRB merges consecutive same-n wet slices in a column except the final wet slice (I == NSL)
        if (last_wet_s > 0) then
          x_a = real(fd_sta(last_wet_s, i), real64); x_b = real(fd_sta(last_wet_s + 1, i), real64)
          call eval_slice_props(xs_eff, x_a, x_b, wse, a_ec_s, p_ec_s, w_ec_s, k_ec_s, &
              split_dry=.false., dedup_mann=.true., split_last_wet=.true.)
          if (a_ec_s >= area_cutoff) then
            x_mid = 0.5_real64 * (x_a + x_b)
            if (x_mid <= xs_eff%lb_sta) then
              sum_kl = sum_kl - k_ec_arr(last_wet_s) + k_ec_s
            else if (x_mid <= xs_eff%rb_sta) then
              sum_kc = sum_kc - k_ec_arr(last_wet_s) + k_ec_s
            else
              sum_kr = sum_kr - k_ec_arr(last_wet_s) + k_ec_s
            end if
            k_ec_arr(last_wet_s) = k_ec_s
            fd_conv(last_wet_s, j0) = real(k_ec_s, c_float)
          end if
        end if
        do s = 1, min(ncols_fd, nb_slices)
          x_mid = 0.5_real64 * (real(fd_sta(s, i), real64) + real(fd_sta(s + 1, i), real64))
          if (x_mid <= xs_eff%lb_sta) then
            if (sum_kl > 1.0e-12_real64) then
              ratio_reg = k_el / sum_kl
            else
              ratio_reg = 0.0_real64
            end if
          else if (x_mid <= xs_eff%rb_sta) then
            if (sum_kc > 1.0e-12_real64) then
              ratio_reg = k_ec / sum_kc
            else
              ratio_reg = 0.0_real64
            end if
          else
            if (sum_kr > 1.0e-12_real64) then
              ratio_reg = k_er / sum_kr
            else
              ratio_reg = 0.0_real64
            end if
          end if
          if (k_tot > 1.0e-12_real64 .and. a_ec_arr(s) > 1.0e-12_real64 .and. p_ec_arr(s) > 1.0e-12_real64) then
            k_adj = k_ec_arr(s) * ratio_reg
            fd_vf(s, j0) = real((k_adj / k_tot) / a_ec_arr(s), c_float)
            fd_sf(s, j0) = real(gamma_w * (a_ec_arr(s) / p_ec_arr(s)) * (ratio_reg * ratio_reg) / (k_tot * k_tot), c_float)
          end if
        end do
      end do
      if (xp_zob(i) > 1.0e30_c_float) then
        if (xs_has_pilot(i) .and. xsec_info(2, i) >= 2) then
          xp_elv(i) = xsec_val(1, xsec_info(1, i) + xsec_info(2, i) - 1)
        else
          xp_elv(i) = xsec_val(1, xsec_info(1, i) + xsec_info(2, i))
        end if
      else
        r_hit = 0
        elv_pick = xsec_val(1, xsec_info(1, i) + 1)
        do k = 1, xsec_info(2, i)
          r = xsec_info(1, i) + k
          if (xsec_val(2, r) <= 0.0_c_float .and. xsec_val(4, r) <= 0.0_c_float) then
            r_hit = k
            elv_pick = xsec_val(1, r)
          end if
        end do
        if (r_hit == 1) then
          xp_elv(i) = real(real(elv_pick, real64) + 0.01_real64 * unit_scale, c_float)
        else
          xp_elv(i) = elv_pick
        end if
      end if
      call free_gp_xs(xs_eff)
      if (mod(i, max(1, n_xs_in / 10)) == 0 .or. i == n_xs_in) then
        write(*, '(A,F10.7)') ' PROGRESS=', real(i) / real(n_xs_in)
      end if
    end do

    ! Build Reach bounds (1-based XS indices)
    n_rch = max(1, x_nrch)
    allocate(rch_icsu(n_rch), rch_icsd(n_rch))
    rch_icsu = 0; rch_icsd = 0
    if (x_nrch > 0) then
      r = 1
      do rr = 1, n_rch
        rch_icsu(rr) = r
        do while (r <= n_xs_in)
          if (r < n_xs_in) then
            h = xnn_to_h5(r); h2 = xnn_to_h5(r + 1)
            if (xs_riv(h) /= xs_riv(h2) .or. xs_rch(h) /= xs_rch(h2)) then
              rch_icsd(rr) = r; r = r + 1; exit
            end if
          else
            rch_icsd(rr) = r; r = r + 1; exit
          end if
          r = r + 1
        end do
        if (rch_icsd(rr) < rch_icsu(rr)) rch_icsd(rr) = min(int(n_xs_in), rch_icsu(rr))
      end do
    else
      n_rch = 1; rch_icsu(1) = 1; rch_icsd(1) = n_xs_in
    end if
    if (x_njunc > 0 .and. rch_icsd(1) >= 1 .and. rch_icsd(1) <= n_xs_in) then
      xsec_info(3, rch_icsd(1)) = -1
    end if

    ! Build Cell Info / Cell Value (or (0,2)/(1,3) on 2D Only)
    if (chk2d_in /= 0) then
      n_cells = 0; tot_cell_rows = 1
      allocate(cell_info(2, 1), cell_val(3, 1))
      cell_info = 0; cell_val = 0.0_c_float
    else
      n_cells = 0
      do i = 1, n_xs_in - 1
        h = xnn_to_h5(i); h2 = xnn_to_h5(i + 1)
        if (xs_riv(h) == xs_riv(h2) .and. xs_rch(h) == xs_rch(h2)) n_cells = n_cells + 1
      end do
      allocate(cell_info(2, max(1, n_cells)))
      cell_info = 0; tot_cell_rows = 0; c_idx = 0
      do i = 1, n_xs_in - 1
        h = xnn_to_h5(i); h2 = xnn_to_h5(i + 1)
        if (xs_riv(h) == xs_riv(h2) .and. xs_rch(h) == xs_rch(h2)) then
          c_idx = c_idx + 1
          z_min_c = min(real(xsec_val(1, xsec_info(1, i) + 1), real64), real(xsec_val(1, xsec_info(1, i+1) + 1), real64))
          top_htab_u = min(real(xp_zstrt(i), real64) + real(xsec_top_cnt(i), real64) * real(xp_zinc(i), real64), xsec_max_el(i))
          top_htab_d = min(real(xp_zstrt(i+1), real64) + real(xsec_top_cnt(i+1), real64) * real(xp_zinc(i+1), real64), &
              xsec_max_el(i + 1))
          z_top_c = max(top_htab_u, top_htab_d)
          dz_c = max(1.0e-4_real64, min(real(xp_zinc(i), real64), real(xp_zinc(i+1), real64)))
          span_c = max(dz_c, z_top_c - z_min_c)
          n_steps_c = int(real(span_c, c_float) / real(dz_c, c_float))
          if (real(n_steps_c, c_float) * real(dz_c, c_float) < real(span_c, c_float)) n_steps_c = n_steps_c + 1
          cnt = max(2, n_steps_c)
          cell_info(1, c_idx) = tot_cell_rows
          cell_info(2, c_idx) = cnt
          tot_cell_rows = tot_cell_rows + cnt
        end if
      end do
      allocate(cell_val(3, max(1, tot_cell_rows)))
      cell_val = 0.0_c_float; c_idx = 0
      do i = 1, n_xs_in - 1
        h = xnn_to_h5(i); h2 = xnn_to_h5(i + 1)
        if (xs_riv(h) == xs_riv(h2) .and. xs_rch(h) == xs_rch(h2)) then
          c_idx = c_idx + 1
          z_min_c = min(real(xsec_val(1, xsec_info(1, i) + 1), real64), real(xsec_val(1, xsec_info(1, i+1) + 1), real64))
          dz_c = max(1.0e-4_real64, min(real(xp_zinc(i), real64), real(xp_zinc(i+1), real64)))
          cnt = cell_info(2, c_idx)
          zf = real(z_min_c, c_float)
          dzf = real(dz_c, c_float)
          r = cell_info(1, c_idx) + 1
          cell_val(1, r) = zf
          cell_val(2, r) = 0.0_c_float
          do k = 2, cnt
            zf = real(zf + dzf, c_float)
            wse = real(zf, real64)
            call eval_slice_aw(xs_tot_all(i), xs_tot_all(i)%sta(1), xs_tot_all(i)%lb_sta, wse, a_tl, w_tl)
            call eval_slice_aw(xs_tot_all(i), xs_tot_all(i)%lb_sta, xs_tot_all(i)%rb_sta, wse, a_tc, w_tc)
            call eval_slice_aw(xs_tot_all(i), xs_tot_all(i)%rb_sta, xs_tot_all(i)%sta(xs_tot_all(i)%npts), wse, a_tr, w_tr)
            call eval_slice_aw(xs_tot_all(i+1), xs_tot_all(i+1)%sta(1), xs_tot_all(i+1)%lb_sta, wse, a_el, w_el)
            call eval_slice_aw(xs_tot_all(i+1), xs_tot_all(i+1)%lb_sta, xs_tot_all(i+1)%rb_sta, wse, a_ec, w_ec)
            call eval_slice_aw(xs_tot_all(i+1), xs_tot_all(i+1)%rb_sta, xs_tot_all(i+1)%sta(xs_tot_all(i+1)%npts), &
                wse, a_er, w_er)
            vol_acc = 0.5_real64 * ((a_tl + a_el) * real(len_l(h), real64) + &
                                    (a_tc + a_ec) * real(len_c(h), real64) + &
                                    (a_tr + a_er) * real(len_r(h), real64))
            c_area  = 0.5_real64 * ((w_tl + w_el) * real(len_l(h), real64) + &
                                    (w_tc + w_ec) * real(len_c(h), real64) + &
                                    (w_tr + w_er) * real(len_r(h), real64))
            r = cell_info(1, c_idx) + k
            cell_val(1, r) = zf
            cell_val(2, r) = real(vol_acc, c_float)
            cell_val(3, r) = real(c_area, c_float)
            cell_val(3, r - 1) = real((real(cell_val(2, r), real64) - real(cell_val(2, r - 1), real64)) / real(dzf, real64), &
                c_float)
          end do
        end if
      end do
    end if

    ! Junction Cells when junctions exist
    if (x_njunc > 0 .and. chk2d_in == 0) then
      allocate(jcell_info(2, x_njunc))
      tot_jc_rows = 0
      do jj = 1, x_njunc
        nup_j = max(1, min(5, x_j_nup(jj)))
        ndn_j = max(1, min(5, x_j_ndn(jj)))
        z_min_c = 1.0e30_real64
        z_top_c = -1.0e30_real64
        dz_c = 1.0e30_real64
        do jb = 1, nup_j
          iu_xs = rch_icsd(max(1, x_j_up(jb, jj)))
          z_min_c = min(z_min_c, real(xsec_val(1, xsec_info(1, iu_xs)+1), real64))
          top_b = real(xp_zstrt(iu_xs), real64) + real(xsec_top_cnt(iu_xs), real64) * real(xp_zinc(iu_xs), real64)
          z_top_c = max(z_top_c, top_b)
          dz_c = min(dz_c, max(1.0e-4_real64, real(xp_zinc(iu_xs), real64)))
        end do
        do jb = 1, ndn_j
          id_xs = rch_icsu(max(1, x_j_dn(jb, jj)))
          z_min_c = min(z_min_c, real(xsec_val(1, xsec_info(1, id_xs)+1), real64))
          top_b = real(xp_zstrt(id_xs), real64) + real(xsec_top_cnt(id_xs), real64) * real(xp_zinc(id_xs), real64)
          z_top_c = max(z_top_c, top_b)
          dz_c = min(dz_c, max(1.0e-4_real64, real(xp_zinc(id_xs), real64)))
        end do
        span_c = max(dz_c, z_top_c - z_min_c)
        n_steps_c = int(real(span_c, c_float) / real(dz_c, c_float))
        if (real(n_steps_c, c_float) * real(dz_c, c_float) < real(span_c, c_float)) n_steps_c = n_steps_c + 1
        n_j_rows = max(2, n_steps_c)
        jcell_info(1, jj) = tot_jc_rows
        jcell_info(2, jj) = n_j_rows
        tot_jc_rows = tot_jc_rows + n_j_rows
      end do
      allocate(jcell_val(3, max(1, tot_jc_rows)))
      jcell_val = 0.0_c_float
      do jj = 1, x_njunc
        nup_j = max(1, min(5, x_j_nup(jj)))
        ndn_j = max(1, min(5, x_j_ndn(jj)))
        z_min_c = 1.0e30_real64
        dz_c = 1.0e30_real64
        do jb = 1, nup_j
          iu_xs = rch_icsd(max(1, x_j_up(jb, jj)))
          z_min_c = min(z_min_c, real(xsec_val(1, xsec_info(1, iu_xs)+1), real64))
          dz_c = min(dz_c, max(1.0e-4_real64, real(xp_zinc(iu_xs), real64)))
        end do
        do jb = 1, ndn_j
          id_xs = rch_icsu(max(1, x_j_dn(jb, jj)))
          z_min_c = min(z_min_c, real(xsec_val(1, xsec_info(1, id_xs)+1), real64))
          dz_c = min(dz_c, max(1.0e-4_real64, real(xp_zinc(id_xs), real64)))
        end do
        if (nup_j >= ndn_j) then
          do jb = 1, nup_j
            j_ll_u(jb) = x_j_len(3*(jb - 1) + 1, jj) * unit_scale
            j_lc_u(jb) = x_j_len(3*(jb - 1) + 2, jj) * unit_scale
            j_lr_u(jb) = x_j_len(3*(jb - 1) + 3, jj) * unit_scale
          end do
          half_l = 0.5_real64 * minval(j_ll_u(1:nup_j))
          half_c = 0.5_real64 * minval(j_lc_u(1:nup_j))
          half_r = 0.5_real64 * minval(j_lr_u(1:nup_j))
          j_ll_u(1:nup_j) = max(0.0_real64, j_ll_u(1:nup_j) - half_l)
          j_lc_u(1:nup_j) = max(0.0_real64, j_lc_u(1:nup_j) - half_c)
          j_lr_u(1:nup_j) = max(0.0_real64, j_lr_u(1:nup_j) - half_r)
          j_ll_d(1:ndn_j) = half_l
          j_lc_d(1:ndn_j) = half_c
          j_lr_d(1:ndn_j) = half_r
        else
          do jb = 1, ndn_j
            j_ll_d(jb) = x_j_len(3*(jb - 1) + 1, jj) * unit_scale
            j_lc_d(jb) = x_j_len(3*(jb - 1) + 2, jj) * unit_scale
            j_lr_d(jb) = x_j_len(3*(jb - 1) + 3, jj) * unit_scale
          end do
          half_l = 0.5_real64 * minval(j_ll_d(1:ndn_j))
          half_c = 0.5_real64 * minval(j_lc_d(1:ndn_j))
          half_r = 0.5_real64 * minval(j_lr_d(1:ndn_j))
          j_ll_d(1:ndn_j) = max(0.0_real64, j_ll_d(1:ndn_j) - half_l)
          j_lc_d(1:ndn_j) = max(0.0_real64, j_lc_d(1:ndn_j) - half_c)
          j_lr_d(1:ndn_j) = max(0.0_real64, j_lr_d(1:ndn_j) - half_r)
          j_ll_u(1:nup_j) = half_l
          j_lc_u(1:nup_j) = half_c
          j_lr_u(1:nup_j) = half_r
        end if
        n_j_rows = jcell_info(2, jj)
        zf = real(z_min_c, c_float)
        dzf = real(dz_c, c_float)
        r = jcell_info(1, jj) + 1
        jcell_val(1, r) = zf
        jcell_val(2, r) = 0.0_c_float
        jcell_val(3, r) = 0.0_c_float
        do k = 2, n_j_rows
          zf = real(zf + dzf, c_float)
          wse = real(zf, real64)
          vol_j = 0.0_real64
          do jb = 1, nup_j
            iu_xs = rch_icsd(max(1, x_j_up(jb, jj)))
            call eval_slice_aw(xs_tot_all(iu_xs), xs_tot_all(iu_xs)%sta(1), xs_tot_all(iu_xs)%lb_sta, wse, a_tl, w_tl)
            call eval_slice_aw(xs_tot_all(iu_xs), xs_tot_all(iu_xs)%lb_sta, xs_tot_all(iu_xs)%rb_sta, wse, a_tc, w_tc)
            call eval_slice_aw(xs_tot_all(iu_xs), xs_tot_all(iu_xs)%rb_sta, &
                xs_tot_all(iu_xs)%sta(xs_tot_all(iu_xs)%npts), wse, a_tr, w_tr)
            vol_j = vol_j + a_tl * j_ll_u(jb) + a_tc * j_lc_u(jb) + a_tr * j_lr_u(jb)
          end do
          do jb = 1, ndn_j
            id_xs = rch_icsu(max(1, x_j_dn(jb, jj)))
            call eval_slice_aw(xs_tot_all(id_xs), xs_tot_all(id_xs)%sta(1), xs_tot_all(id_xs)%lb_sta, wse, a_tl, w_tl)
            call eval_slice_aw(xs_tot_all(id_xs), xs_tot_all(id_xs)%lb_sta, xs_tot_all(id_xs)%rb_sta, wse, a_tc, w_tc)
            call eval_slice_aw(xs_tot_all(id_xs), xs_tot_all(id_xs)%rb_sta, &
                xs_tot_all(id_xs)%sta(xs_tot_all(id_xs)%npts), wse, a_tr, w_tr)
            vol_j = vol_j + a_tl * j_ll_d(jb) + a_tc * j_lc_d(jb) + a_tr * j_lr_d(jb)
          end do
          r = jcell_info(1, jj) + k
          jcell_val(1, r) = zf
          jcell_val(2, r) = real(vol_j, c_float)
          jcell_val(3, r) = real((real(jcell_val(2, r), real64) - real(jcell_val(2, r - 1), real64)) / real(dzf, real64), &
              c_float)
        end do
      end do
    end if

    do i = 1, n_xs_in
      call free_gp_xs(xs_tot_all(i))
    end do
    deallocate(xs_tot_all)

    ! Build Node Attributes, NODE2ICS, IBC_CON, Reach Connections, Skyline, Storage Areas
    if (x_nnodes >= n_xs_in .and. x_nnodes > 0) then
      n_nodes = x_nnodes
    else
      n_nodes = max(0, int(n_sa_rows)) + int(n_xs_in)
    end if
    allocate(nd_riv(n_nodes), nd_rch(n_nodes), nd_rs(n_nodes), nd_nm(n_nodes), nd_typ(n_nodes))
    allocate(nd_snet(n_nodes), node2ics(n_nodes), ics2node(n_nodes), node2ibc(n_nodes), node2nrc(n_nodes))
    nd_riv = ' '; nd_rch = ' '; nd_rs = ' '; nd_nm = ' '; nd_typ = ' '
    nd_snet = 0; node2ics = 0; ics2node = 0; node2ibc = 0; node2nrc = 0

    if (x_nnodes == n_nodes .and. x_nnodes >= n_xs_in) then
      nd_riv = x_nd_riv(1:n_nodes); nd_rch = x_nd_rch(1:n_nodes); nd_rs = x_nd_rs(1:n_nodes)
      nd_nm = x_nd_nm(1:n_nodes); nd_typ = x_nd_typ(1:n_nodes); nd_snet = x_nd_snet(1:n_nodes)
      k = 0; nibc = 0; nnrc = 0
      do i = 1, n_nodes
        if (nd_snet(i) == 1) then
          k = k + 1
          if (has_h5_xs .and. k <= n_xs_in) then
            h = xnn_to_h5(k)
            nd_riv(i) = xs_riv(h); nd_rch(i) = xs_rch(h); nd_rs(i) = xs_rs(h); nd_nm(i) = xs_nm(h)
          end if
          node2ics(i) = k
          if (k <= n_nodes) ics2node(k) = i
        else
          node2ics(i) = k
          if (nd_snet(i) /= 8 .and. nd_snet(i) /= 12 .and. nd_snet(i) > 0) then
            nibc = nibc + 1
            node2ibc(i) = nibc
            if (nd_snet(i) /= 6) then
              nnrc = nnrc + 1
              node2nrc(i) = nnrc
            end if
          end if
        end if
      end do
    else
      if (n_sa_rows > 0) then
        allocate(sa_nm(n_sa_rows))
        rc2 = gp_h5_read_sa_names(fid_in, n_sa_rows, sa_nm)
        do i = 1, n_sa_rows
          if (i <= n_nodes) then
            nd_nm(i) = sa_nm(i); nd_typ(i) = 'Storage Area    '; nd_snet(i) = 8
          end if
        end do
        deallocate(sa_nm)
      end if
      do i = 1, n_xs_in
        h = xnn_to_h5(i); k = max(0, int(n_sa_rows)) + i
        if (k >= 1 .and. k <= n_nodes) then
          nd_riv(k) = xs_riv(h); nd_rch(k) = xs_rch(h); nd_rs(k) = xs_rs(h)
          nd_nm(k) = xs_nm(h); nd_typ(k) = 'Cross Section   '; nd_snet(k) = 1
          node2ics(k) = i; ics2node(i) = k
        end if
      end do
      nibc = 0; nnrc = 0
    end if

    ! Write Property Tables
    rc2 = gp_h5_write_i32_2d(fid_in, cstr('/Geometry/Cross Sections/Property Tables/XSEC Info'), n_xs_in, 3, xsec_info)
    call set_col_attr3(fid_in, '/Geometry/Cross Sections/Property Tables/XSEC Info', 'Starting Index', 'Count', 'DS Cell')
    rc2 = gp_h5_write_xsec_value_u(fid_in, tot_xs_rows, xsec_val, is_si_in)

    rc2 = gp_h5_write_i32_2d(fid_in, cstr('/Geometry/Cross Sections/Property Tables/Cell Info'), n_cells, 2, cell_info)
    call set_col_attr2(fid_in, '/Geometry/Cross Sections/Property Tables/Cell Info', 'Starting Index', 'Count')
    rc2 = gp_h5_write_cell_value_u(fid_in, cstr('/Geometry/Cross Sections/Property Tables/Cell Value'), &
        tot_cell_rows, cell_val, is_si_in)

    if (x_njunc > 0 .and. chk2d_in == 0) then
      rc2 = gp_h5_write_i32_2d(fid_in, cstr('/Geometry/Cross Sections/Property Tables/Junction Cell Info'), &
          x_njunc, 2, jcell_info)
      call set_col_attr2(fid_in, '/Geometry/Cross Sections/Property Tables/Junction Cell Info', 'Starting Index', 'Count')
      rc2 = gp_h5_write_cell_value_u(fid_in, cstr('/Geometry/Cross Sections/Property Tables/Junction Cell Value'), &
          tot_jc_rows, jcell_val, is_si_in)
      deallocate(jcell_info, jcell_val)
    end if

    ! Write Flow Distribution + attributes
    rc2 = gp_h5_write_i32_2d(fid_in, cstr('/Geometry/Cross Sections/Flow Distribution/Info'), n_xs_in, 3, fd_info)
    rc2 = gp_h5_write_f32_2d(fid_in, cstr('/Geometry/Cross Sections/Flow Distribution/Stations'), &
        n_xs_in, n_fd_sta_cols, fd_sta(1:n_fd_sta_cols, 1:n_xs_in))
    rc2 = gp_h5_set_attr_str_scalar(fid_in, cstr('Geometry/Cross Sections/Flow Distribution/Stations'), &
        cstr('Flow Distribution Stations'), cstr('Flow Distribution station for XSEC'))
    rc2 = gp_h5_write_f32_2d(fid_in, cstr('/Geometry/Cross Sections/Flow Distribution/Water Surface'), &
        tot_fd_rows + extra_fd, 3, fd_ws)
    rc2 = gp_h5_set_attr_str_scalar(fid_in, cstr('Geometry/Cross Sections/Flow Distribution/Water Surface'), &
        cstr('Column 1'), cstr('Water Surface Elevation'))
    rc2 = gp_h5_set_attr_str_scalar(fid_in, cstr('Geometry/Cross Sections/Flow Distribution/Water Surface'), &
        cstr('Column 2'), cstr('Starting WSEL station for XSEC'))
    rc2 = gp_h5_set_attr_str_scalar(fid_in, cstr('Geometry/Cross Sections/Flow Distribution/Water Surface'), &
        cstr('Column 3'), cstr('Ending WSEL station for XSEC'))
    rc2 = gp_h5_write_f32_2d(fid_in, cstr('/Geometry/Cross Sections/Flow Distribution/Area'), &
        tot_fd_rows + extra_fd, ncols_fd, fd_area)
    rc2 = gp_h5_write_f32_2d(fid_in, cstr('/Geometry/Cross Sections/Flow Distribution/Conveyance'), &
        tot_fd_rows + extra_fd, ncols_fd, fd_conv)
    rc2 = gp_h5_write_f32_2d(fid_in, cstr('/Geometry/Cross Sections/Flow Distribution/Flow Normalized Shear Factor'), &
        tot_fd_rows + extra_fd, ncols_fd, fd_sf)
    rc2 = gp_h5_set_attr_str_scalar(fid_in, cstr('Geometry/Cross Sections/Flow Distribution/Flow Normalized Shear Factor'), &
        cstr('Fraction Shear'), cstr('Multiply by Total Q^2 for Shear'))
    rc2 = gp_h5_set_attr_str_scalar(fid_in, cstr('Geometry/Cross Sections/Flow Distribution/Flow Normalized Shear Factor'), &
        cstr('Units'), cstr(merge('N*s^2/m^8   ', 'lbf*s^2/ft^8', is_si_in /= 0)))
    rc2 = gp_h5_write_f32_2d(fid_in, cstr('/Geometry/Cross Sections/Flow Distribution/Flow Normalized Velocity Factor'), &
        tot_fd_rows + extra_fd, ncols_fd, fd_vf)
    rc2 = gp_h5_set_attr_str_scalar(fid_in, cstr('Geometry/Cross Sections/Flow Distribution/Flow Normalized Velocity Factor'), &
        cstr('Fraction Velocity'), cstr('Multiply by Total Q for Velocity'))
    rc2 = gp_h5_set_attr_str_scalar(fid_in, cstr('Geometry/Cross Sections/Flow Distribution/Flow Normalized Velocity Factor'), &
        cstr('Units'), cstr(merge('1/m^2 ', '1/ft^2', is_si_in /= 0)))
    rc2 = gp_h5_write_f32_2d(fid_in, cstr('/Geometry/Cross Sections/Flow Distribution/Top Width'), &
        tot_fd_rows + extra_fd, ncols_fd, fd_tw)
    rc2 = gp_h5_write_f32_2d(fid_in, cstr('/Geometry/Cross Sections/Flow Distribution/Wetted Perimeter'), &
        tot_fd_rows + extra_fd, ncols_fd, fd_wp)

    ! Write Node Attributes & NODE2ICS
    rc2 = gp_h5_write_node_attributes(fid_in, n_nodes, nd_riv, nd_rch, nd_rs, nd_nm, nd_typ, nd_snet)
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/NODE2ICS/ICS2NODE'), n_nodes, ics2node)
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/NODE2ICS/NODE2IBC'), n_nodes, node2ibc)
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/NODE2ICS/NODE2ICS'), n_nodes, node2ics)
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/NODE2ICS/NODE2NRC'), n_nodes, node2nrc)
    rc2 = gp_h5_set_attr_i32(fid_in, cstr('Geometry/GeomPreprocess/NODE2ICS'), cstr('NUM'), n_nodes)

    ! Write XSEC Properties
    rc2 = gp_h5_write_f32_1d(fid_in, cstr('/Geometry/GeomPreprocess/XSEC Properties/ELV'), n_xs_in, xp_elv)
    rc2 = gp_h5_write_f32_1d(fid_in, cstr('/Geometry/GeomPreprocess/XSEC Properties/ZSTRT'), n_xs_in, xp_zstrt)
    rc2 = gp_h5_write_f32_1d(fid_in, cstr('/Geometry/GeomPreprocess/XSEC Properties/ZINC'), n_xs_in, xp_zinc)
    rc2 = gp_h5_write_f32_1d(fid_in, cstr('/Geometry/GeomPreprocess/XSEC Properties/ZMN'), n_xs_in, xp_zmn)
    rc2 = gp_h5_write_f32_1d(fid_in, cstr('/Geometry/GeomPreprocess/XSEC Properties/Priessman Elevation'), n_xs_in, xp_pe)
    rc2 = gp_h5_write_f32_1d(fid_in, cstr('/Geometry/GeomPreprocess/XSEC Properties/Priessman Width'), n_xs_in, xp_pw)
    rc2 = gp_h5_write_f32_1d(fid_in, cstr('/Geometry/GeomPreprocess/XSEC Properties/SLGCH'), n_xs_in, xp_slgch)
    rc2 = gp_h5_write_f32_1d(fid_in, cstr('/Geometry/GeomPreprocess/XSEC Properties/SLGV'), n_xs_in, xp_slgv)
    rc2 = gp_h5_write_f32_1d(fid_in, cstr('/Geometry/GeomPreprocess/XSEC Properties/Top of Pilot Channel'), n_xs_in, xp_topp)
    rc2 = gp_h5_write_f32_1d(fid_in, cstr('/Geometry/GeomPreprocess/XSEC Properties/Z_OB_Store'), n_xs_in, xp_zob)
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/XSEC Properties/Manning Flow Table'), n_xs_in, xp_mft)
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/XSEC Properties/Manning Seasonal Table'), n_xs_in, xp_mst)
    rc2 = gp_h5_set_attr_i32(fid_in, cstr('Geometry/GeomPreprocess/XSEC Properties'), cstr('ICS'), n_xs_in)

    ! Write Storage Areas (NSAC + NSACON when SAs present or 2D Only)
    if (x_nsa > 0) then
      allocate(nsac(x_nsa), nsacon(max(1, n_rch)))
      nsac = 0; n_nsac_con = 0
      do rr = 1, x_nrch
        sa_id = x_rch_tosa(rr)
        if (sa_id >= 1 .and. sa_id <= x_nsa) then
          nsac(sa_id) = nsac(sa_id) + 1
          n_nsac_con = n_nsac_con + 1
          nsacon(n_nsac_con) = rch_icsd(rr)
        end if
      end do
      rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/Storage Areas/NSAC'), int(x_nsa, c_int32_t), nsac)
      if (n_nsac_con > 0) then
        rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/Storage Areas/NSACON'), &
            int(n_nsac_con, c_int32_t), nsacon(1:n_nsac_con))
      end if
      deallocate(nsac, nsacon)
    else if (chk2d_in /= 0) then
      zero_arr(1) = 0
      rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/Storage Areas/NSAC'), 1_c_int32_t, zero_arr)
    end if

    ! Track SA connectivity for Skyline
    allocate(sa_last_xs(max(1, x_nsa)))
    allocate(lat_from_xs(max(1, n_nodes)), lat_to_sa(max(1, n_nodes)), conn_sa(2, max(1, n_nodes)))
    sa_last_xs = 0; n_lat_edges = 0; lat_from_xs = 0; lat_to_sa = 0; conn_sa = 0; n_con_edges = 0

    ! Write IBC_CON
    rc2 = gp_h5_ensure_group(fid_in, cstr('/Geometry/GeomPreprocess/IBC_CON'))
    rc2 = gp_h5_set_attr_i32(fid_in, cstr('Geometry/GeomPreprocess/IBC_CON'), cstr('NIBC'), int(nibc, c_int32_t))
    n_sa_1d = 0
    do i = 1, x_nsa; if (.not. x_sa_is2d(i)) n_sa_1d = n_sa_1d + 1; end do
    rc2 = gp_h5_set_attr_i32(fid_in, cstr('Geometry/GeomPreprocess/IBC_CON'), cstr('MSP'), &
        merge(2_c_int32_t, 0_c_int32_t, n_sa_1d > 0))
    if (nibc > 0) then
      allocate(ibc_i1(nibc), ibc_ix(nibc), ibc_typ(nibc), ibc_n1(nibc), ibc_n2(nibc), ibc_nls(nibc))
      allocate(ibc_hc(nibc), ibc_nd(nibc), ibc_nt(nibc), ibc_tp(nibc))
      allocate(ibc_ap(nibc), ibc_bp(nibc), ibc_ct(nibc), ibc_nm(nibc))
      ibc_i1 = 0; ibc_ix = 0; ibc_typ = 0; ibc_n1 = 0; ibc_n2 = 0; ibc_nls = 0
      ibc_hc = 0; ibc_nd = 0; ibc_nt = 0; ibc_tp = 0
      ibc_ap = ' '; ibc_bp = ' '; ibc_ct = ' '; ibc_nm = ' '
      k = 0; jj = 0; p_idx = 0; any_conn9 = 0
      do i = 1, n_nodes
        if (node2ibc(i) <= 0) cycle
        k = node2ibc(i)
        ibc_nd(k) = i
        ibc_nt(k) = nd_snet(i)
        st_m = 0
        do rr2 = 1, n_h5_st
          if (st_snn(rr2) == i) then; st_m = rr2; exit; end if
        end do
        if (nd_snet(i) == 9) then
          any_conn9 = 1
          jj = jj + 1
          ibc_ix(k) = node2nrc(i); ibc_typ(k) = 9; ibc_tp(k) = jj; ibc_hc(k) = jj
          from_sa = jj; to_sa = min(max(1, x_nsa), jj + 1)
          if (st_m > 0 .and. x_nsa > 0) then
            do rr2 = 1, x_nsa
              if (trim(adjustl(x_sa_nm(rr2))) == trim(adjustl(st_ussa(st_m)))) from_sa = rr2
              if (trim(adjustl(x_sa_nm(rr2))) == trim(adjustl(st_dssa(st_m)))) to_sa = rr2
            end do
          end if
          ibc_n1(k) = -from_sa; ibc_n2(k) = 0; ibc_nls(k) = -to_sa
          ibc_ap(k) = 'SA Connection'; ibc_bp(k) = trim(nd_nm(i)); ibc_ct(k) = 'CV'; ibc_nm(k) = trim(nd_nm(i))
          if (from_sa >= 1 .and. from_sa <= x_nsa) sa_last_xs(from_sa) = max(1, sa_last_xs(from_sa))
          if (to_sa >= 1 .and. to_sa <= x_nsa) sa_last_xs(to_sa) = max(1, sa_last_xs(to_sa))
          n_con_edges = n_con_edges + 1
          conn_sa(1, n_con_edges) = from_sa; conn_sa(2, n_con_edges) = to_sa
        else if (nd_snet(i) == 6) then
          p_idx = p_idx + 1
          ibc_ix(k) = p_idx; ibc_typ(k) = 3; ibc_tp(k) = p_idx
          r = node2ics(i)
          to_sa = p_idx
          if (st_m > 0 .and. x_nsa > 0) then
            do rr2 = 1, x_nsa
              if (trim(adjustl(x_sa_nm(rr2))) == trim(adjustl(st_dssa(st_m)))) then; to_sa = rr2; exit; end if
            end do
          end if
          ibc_i1(k) = r; ibc_n1(k) = r; ibc_n2(k) = r; ibc_nls(k) = -to_sa
          ibc_ap(k) = trim(nd_riv(i)) // ' ' // trim(nd_rch(i)); ibc_bp(k) = trim(nd_rs(i)) // ' Lat Struct'
          ibc_ct(k) = 'LA'
          if (to_sa >= 1 .and. to_sa <= x_nsa .and. r >= 1) then
            sa_last_xs(to_sa) = max(sa_last_xs(to_sa), r)
            n_lat_edges = n_lat_edges + 1
            lat_from_xs(n_lat_edges) = r; lat_to_sa(n_lat_edges) = to_sa
          end if
        else
          r = node2ics(i)
          ibc_i1(k) = r; ibc_n1(k) = r; ibc_n2(k) = min(int(n_xs_in), r + 1)
          ibc_typ(k) = 5; ibc_ix(k) = node2nrc(i)
          ibc_ap(k) = trim(nd_riv(i)) // ' ' // trim(nd_rch(i))
          ibc_bp(k) = trim(nd_rs(i)) // ' Inl Struct'
          if (nd_snet(i) == 3) then
            ibc_ct(k) = 'BR'
          else
            ibc_ct(k) = 'CV'
          end if
        end if
      end do
      any_2d_sa = .false.
      if (x_nsa > 0) then
        any_2d_sa = any(x_sa_is2d(1:x_nsa))
      end if
      if (any_conn9 == 0 .and. any_2d_sa) then
        do k = 1, nibc
          if (len_trim(ibc_nm(k)) == 0) ibc_nm(k) = '0'
        end do
      end if
      ap_w = 1; bp_w = 1; nm_w = 16
      do k = 1, nibc
        ap_w = max(ap_w, len_trim(ibc_ap(k)))
        bp_w = max(bp_w, len_trim(ibc_bp(k)))
        nm_w = max(nm_w, len_trim(ibc_nm(k)))
      end do
      allocate(cbuf_ap(ap_w * nibc), cbuf_bp(bp_w * nibc), cbuf_ct(2 * nibc), cbuf_nm(nm_w * nibc))
      call pad_var_arr(nibc, ap_w, ibc_ap, cbuf_ap); rc2 = gp_h5_write_str_1d(fid_in, cstr('/Geometry/GeomPreprocess/IBC_CON/APART'), nibc, int(ap_w, c_int32_t), cbuf_ap)
      call pad_var_arr(nibc, bp_w, ibc_bp, cbuf_bp); rc2 = gp_h5_write_str_1d(fid_in, cstr('/Geometry/GeomPreprocess/IBC_CON/BPART'), nibc, int(bp_w, c_int32_t), cbuf_bp)
      call pad_var_arr(nibc, 2,    ibc_ct, cbuf_ct); rc2 = gp_h5_write_str_1d(fid_in, cstr('/Geometry/GeomPreprocess/IBC_CON/CIBCTYP'), nibc, 2_c_int32_t, cbuf_ct)
      if (any_conn9 /= 0 .or. any_2d_sa) then
        call pad_var_arr(nibc, nm_w, ibc_nm, cbuf_nm); rc2 = gp_h5_write_str_1d(fid_in, cstr('/Geometry/GeomPreprocess/IBC_CON/NAME'), nibc, int(nm_w, c_int32_t), cbuf_nm)
      end if
      rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/IBC_CON/I1IBC'), nibc, ibc_i1)
      rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/IBC_CON/IBCIX'), nibc, ibc_ix)
      rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/IBC_CON/IBCTYP'), nibc, ibc_typ)
      rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/IBC_CON/N1IBC'), nibc, ibc_n1)
      rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/IBC_CON/N2IBC'), nibc, ibc_n2)
      rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/IBC_CON/NLSCON'), nibc, ibc_nls)
      rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/IBC_CON/snet_hc_pt'), nibc, ibc_hc)
      rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/IBC_CON/snet_node_pt'), nibc, ibc_nd)
      rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/IBC_CON/snet_node_type'), nibc, ibc_nt)
      rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/IBC_CON/snet_type_pt'), nibc, ibc_tp)
      deallocate(ibc_i1, ibc_ix, ibc_typ, ibc_n1, ibc_n2, ibc_nls, ibc_hc, ibc_nd, ibc_nt, ibc_tp)
      deallocate(ibc_ap, ibc_bp, ibc_ct, ibc_nm, cbuf_ap, cbuf_bp, cbuf_ct, cbuf_nm)
    end if

    ! Write Reach Connections & Skyline
    nrow_sky = 2 * int(n_xs_in) + n_sa_1d
    allocate(rc_iust(n_rch), rc_idst(n_rch), rc_nnuc(n_rch), rc_nndc(n_rch))
    allocate(rc_iruc(5, n_rch), rc_irdc(5, n_rch), rc_nuc(5, n_rch), rc_ndc(5, n_rch))
    allocate(rc_qsu(5, n_rch), rc_qsd(5, n_rch))
    rc_iust = 0; rc_idst = 0; rc_nnuc = 0; rc_nndc = 0
    rc_iruc = 0; rc_irdc = 0; rc_nuc = 0; rc_ndc = 0
    rc_qsu = 0.0_c_float; rc_qsd = 0.0_c_float
    do jj = 1, x_njunc
      if (x_j_nup(jj) == 1 .and. x_j_ndn(jj) >= 2) then
        r = x_j_up(1, jj)
        if (r >= 1 .and. r <= n_rch) then
          rc_idst(r) = 5; rc_nndc(r) = x_j_ndn(jj)
          do s = 1, min(4, x_j_ndn(jj))
            rc_irdc(s, r) = x_j_dn(s, jj)
            rc_ndc(s, r)  = rch_icsu(x_j_dn(s, jj))
            rc_qsd(s, r)  = -1.0_c_float
          end do
          rc_ndc(min(5, x_j_ndn(jj)+1), r) = rch_icsd(r); rc_qsd(min(5, x_j_ndn(jj)+1), r) = 1.0_c_float
        end if
        do s = 1, x_j_ndn(jj)
          rr = x_j_dn(s, jj)
          if (rr >= 1 .and. rr <= n_rch) then
            rc_iust(rr) = 3; rc_nnuc(rr) = 1; rc_iruc(1, rr) = r; rc_nuc(1, rr) = rch_icsd(r)
          end if
        end do
      else if (x_j_nup(jj) >= 2 .and. x_j_ndn(jj) == 1) then
        rr = x_j_dn(1, jj)
        do s = 1, x_j_nup(jj)
          r = x_j_up(s, jj)
          if (r >= 1 .and. r <= n_rch) then
            rc_idst(r) = 6; rc_nndc(r) = 1; rc_irdc(1, r) = rr; rc_ndc(1, r) = rch_icsu(rr)
          end if
        end do
        if (rr >= 1 .and. rr <= n_rch) then
          rc_iust(rr) = 2; rc_nnuc(rr) = x_j_nup(jj)
          do s = 1, min(4, x_j_nup(jj))
            rc_iruc(s, rr) = x_j_up(s, jj)
            rc_nuc(s, rr)  = rch_icsd(x_j_up(s, jj))
            rc_qsu(s, rr)  = 1.0_c_float
          end do
          rc_nuc(min(5, x_j_nup(jj)+1), rr) = rch_icsu(rr); rc_qsu(min(5, x_j_nup(jj)+1), rr) = -1.0_c_float
        end if
      end if
    end do
    do rr = 1, min(n_rch, x_nrch)
      if (x_rch_tosa(rr) > 0) then
        sa_id = x_rch_tosa(rr)
        rc_idst(rr) = 7; rc_nndc(rr) = 1; rc_irdc(1, rr) = -sa_id; rc_ndc(1, rr) = sa_id
        if (sa_id <= x_nsa) sa_last_xs(sa_id) = max(sa_last_xs(sa_id), rch_icsd(rr))
      end if
    end do

    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/Reach Connections/ICSD'), n_rch, rch_icsd)
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/Reach Connections/ICSU'), n_rch, rch_icsu)
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/Reach Connections/IDSTYP'), n_rch, rc_idst)
    rc2 = gp_h5_write_i32_2d(fid_in, cstr('/Geometry/GeomPreprocess/Reach Connections/IRDCON'), n_rch, 5, rc_irdc)
    rc2 = gp_h5_write_i32_2d(fid_in, cstr('/Geometry/GeomPreprocess/Reach Connections/IRUCON'), n_rch, 5, rc_iruc)
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/Reach Connections/IUSTYP'), n_rch, rc_iust)
    rc2 = gp_h5_write_i32_2d(fid_in, cstr('/Geometry/GeomPreprocess/Reach Connections/NDCON'), n_rch, 5, rc_ndc)
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/Reach Connections/NNDCON'), n_rch, rc_nndc)
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/Reach Connections/NNUCON'), n_rch, rc_nnuc)
    rc2 = gp_h5_write_i32_2d(fid_in, cstr('/Geometry/GeomPreprocess/Reach Connections/NUCON'), n_rch, 5, rc_nuc)
    rc2 = gp_h5_write_f32_2d(fid_in, cstr('/Geometry/GeomPreprocess/Reach Connections/QSIGND'), n_rch, 5, rc_qsd)
    rc2 = gp_h5_write_f32_2d(fid_in, cstr('/Geometry/GeomPreprocess/Reach Connections/QSIGNU'), n_rch, 5, rc_qsu)
    rc2 = gp_h5_set_attr_i32(fid_in, cstr('Geometry/GeomPreprocess/Reach Connections'), cstr('NRCH'), n_rch)
    rc2 = gp_h5_set_attr_i32(fid_in, cstr('Geometry/GeomPreprocess/Reach Connections'), cstr('NROW'), nrow_sky)

    allocate(sk_icsprw(nrow_sky), sk_idia(nrow_sky), sk_ihigh(nrow_sky))
    allocate(sk_ileft(nrow_sky), sk_iright(nrow_sky), sk_irowz(n_xs_in), sk_irowzsa(max(1, x_nsa)))
    sk_ihigh = 0; sk_ileft = 0; sk_iright = 0; sk_idia = 1; sk_irowz = 0; sk_irowzsa = 0
    k = 0
    do rr = 1, n_rch
      do i = rch_icsu(rr), rch_icsd(rr)
        if (i >= 1 .and. i <= n_xs_in) then
          k = k + 2; sk_irowz(i) = k
        end if
      end do
      do s = 1, x_nsa
        if (.not. x_sa_is2d(s) .and. sk_irowzsa(s) == 0 .and. &
            sa_last_xs(s) >= rch_icsu(rr) .and. sa_last_xs(s) <= rch_icsd(rr)) then
          k = k + 1; sk_irowzsa(s) = k
        end if
      end do
    end do
    do s = 1, x_nsa
      if (.not. x_sa_is2d(s) .and. sk_irowzsa(s) == 0) then
        k = k + 1; sk_irowzsa(s) = k
      end if
    end do

    do i = 1, n_xs_in
      if (sk_irowz(i) >= 2 .and. sk_irowz(i) <= nrow_sky) then
        sk_iright(sk_irowz(i) - 1) = 1
        sk_iright(sk_irowz(i)) = 2
      end if
    end do
    do rr = 1, n_rch
      if (rc_idst(rr) == 0 .and. rch_icsd(rr) >= 1 .and. rch_icsd(rr) <= n_xs_in) then
        if (sk_irowz(rch_icsd(rr)) >= 1 .and. sk_irowz(rch_icsd(rr)) <= nrow_sky) then
          sk_iright(sk_irowz(rch_icsd(rr))) = 0
        end if
      end if
    end do

    do rr = 1, n_rch
      if (rch_icsu(rr) < 1 .or. rch_icsd(rr) < rch_icsu(rr)) cycle
      i = rch_icsu(rr)
      if (rc_iust(rr) == 0) then
        if (i < rch_icsd(rr)) then
          hi_r = sk_irowz(i + 1); lo_r = sk_irowz(i) - 1
          sk_ihigh(hi_r) = max(sk_ihigh(hi_r), hi_r - lo_r)
        end if
      else if (rc_iust(rr) == 3 .and. rc_nnuc(rr) >= 1) then
        iu_xs = rc_nuc(1, rr)
        if (iu_xs >= 1 .and. iu_xs <= n_xs_in) then
          a_r = sk_irowz(iu_xs); b_r = sk_irowz(i) - 1
          hi_r = max(a_r, b_r); lo_r = min(a_r, b_r)
          sk_ileft(hi_r) = max(sk_ileft(hi_r), hi_r - lo_r)
          sk_ihigh(hi_r) = max(sk_ihigh(hi_r), hi_r - lo_r)
        end if
      else if (rc_iust(rr) == 2) then
        do s = 1, rc_nnuc(rr)
          iu_xs = rc_nuc(s, rr)
          if (iu_xs >= 1 .and. iu_xs <= n_xs_in) then
            a_r = sk_irowz(i) - 1; b_r = sk_irowz(iu_xs) - 1
            if (a_r > b_r) sk_ileft(a_r) = max(sk_ileft(a_r), a_r - b_r)
            a_r = sk_irowz(i); b_r = sk_irowz(iu_xs)
            if (a_r > b_r) sk_ihigh(a_r) = max(sk_ihigh(a_r), a_r - b_r)
          end if
        end do
      end if

      do i = rch_icsu(rr), rch_icsd(rr) - 1
        a_r = sk_irowz(i); b_r = sk_irowz(i) - 1
        sk_ileft(a_r) = max(sk_ileft(a_r), a_r - b_r)
        sk_ihigh(a_r) = max(sk_ihigh(a_r), a_r - b_r)

        a_r = sk_irowz(i + 1) - 1; b_r = sk_irowz(i) - 1
        sk_ileft(a_r) = max(sk_ileft(a_r), a_r - b_r)
        if (i == rch_icsu(rr) .and. rc_iust(rr) == 0) then
          sk_ihigh(a_r) = max(sk_ihigh(a_r), a_r - b_r)
        else
          sk_ihigh(a_r) = max(sk_ihigh(a_r), a_r - sk_irowz(i))
        end if

        a_r = sk_irowz(i + 1); b_r = sk_irowz(i)
        sk_ileft(a_r) = max(sk_ileft(a_r), a_r - (sk_irowz(i + 1) - 1))
        sk_ihigh(a_r) = max(sk_ihigh(a_r), a_r - b_r)
      end do
      if (rch_icsu(rr) == rch_icsd(rr)) then
        a_r = sk_irowz(rch_icsu(rr)); b_r = a_r - 1
        sk_ileft(a_r) = max(sk_ileft(a_r), 1)
        sk_ihigh(a_r) = max(sk_ihigh(a_r), 1)
      end if

      if (rc_idst(rr) == 7 .and. rc_ndc(1, rr) >= 1 .and. rc_ndc(1, rr) <= x_nsa) then
        sa_id = rc_ndc(1, rr)
        if (sk_irowzsa(sa_id) > 0) then
          a_r = sk_irowz(rch_icsd(rr)); b_r = sk_irowzsa(sa_id)
          hi_r = max(a_r, b_r); lo_r = min(a_r, b_r)
          sk_ileft(hi_r) = max(sk_ileft(hi_r), hi_r - lo_r)
          sk_ihigh(hi_r) = max(sk_ihigh(hi_r), hi_r - lo_r)
        end if
      end if
    end do

    do s = 1, n_con_edges
      from_sa = conn_sa(1, s); to_sa = conn_sa(2, s)
      if (from_sa >= 1 .and. from_sa <= x_nsa .and. to_sa >= 1 .and. to_sa <= x_nsa) then
        a_r = sk_irowzsa(from_sa); b_r = sk_irowzsa(to_sa)
        if (a_r > 0 .and. b_r > 0) then
          hi_r = max(a_r, b_r); lo_r = min(a_r, b_r)
          sk_ileft(hi_r) = max(sk_ileft(hi_r), hi_r - lo_r)
          sk_ihigh(hi_r) = max(sk_ihigh(hi_r), hi_r - lo_r)
        end if
      end if
    end do

    do s = 1, n_lat_edges
      iu_xs = lat_from_xs(s); sa_id = lat_to_sa(s)
      if (iu_xs >= 1 .and. iu_xs <= n_xs_in .and. sa_id >= 1 .and. sa_id <= x_nsa) then
        a_r = sk_irowz(iu_xs); b_r = sk_irowzsa(sa_id)
        if (a_r > 0 .and. b_r > 0) then
          hi_r = max(a_r, b_r); lo_r = min(a_r, b_r)
          sk_ileft(hi_r) = max(sk_ileft(hi_r), hi_r - lo_r)
          sk_ihigh(hi_r) = max(sk_ihigh(hi_r), hi_r - lo_r)
        end if
      end if
    end do

    do rr = 1, n_rch
      if ((rc_idst(rr) == 6 .or. rc_idst(rr) == 7) .and. rch_icsd(rr) >= 1 .and. rch_icsd(rr) <= n_xs_in) then
        sk_ileft(sk_irowz(rch_icsd(rr))) = 0
      end if
    end do

    if (nrow_sky >= 1) sk_idia(1) = 1
    do r = 2, nrow_sky
      sk_idia(r) = sk_idia(r - 1) + sk_ileft(r - 1) + sk_ihigh(r) + 1
    end do

    allocate(sk_cols_cur(nrow_sky), sk_cols_prev(nrow_sky))
    allocate(sk_icsp_buf(max(16, nrow_sky * 32)), sk_icidx_buf(nrow_sky + 2))
    n_prev_c = -1; n_sp = 0; n_pat = 0; sk_icsprw = 1
    do r = 1, nrow_sky
      n_cur_c = 0
      do k = r + sk_iright(r) + 1, nrow_sky
        if (sk_ihigh(k) >= k - r) then
          n_cur_c = n_cur_c + 1
          sk_cols_cur(n_cur_c) = k
        end if
      end do
      b_ok = (n_cur_c /= n_prev_c)
      if (.not. b_ok .and. n_cur_c > 0) then
        if (any(sk_cols_cur(1:n_cur_c) /= sk_cols_prev(1:n_cur_c))) b_ok = .true.
      end if
      if (b_ok) then
        n_pat = n_pat + 1
        sk_icidx_buf(n_pat) = n_sp + 1
        do s = 1, n_cur_c
          n_sp = n_sp + 1
          if (n_sp + 1 > size(sk_icsp_buf)) then
            allocate(sk_tmp(max(size(sk_icsp_buf) * 2, n_sp + n_cur_c + 16)))
            sk_tmp(1:n_sp - 1) = sk_icsp_buf(1:n_sp - 1)
            call move_alloc(sk_tmp, sk_icsp_buf)
          end if
          sk_icsp_buf(n_sp) = sk_cols_cur(s)
        end do
        n_prev_c = n_cur_c
        if (n_cur_c > 0) sk_cols_prev(1:n_cur_c) = sk_cols_cur(1:n_cur_c)
      end if
      sk_icsprw(r) = n_pat
    end do
    sk_icidx_buf(n_pat + 1) = n_sp + 1
    if (n_sp + 1 > size(sk_icsp_buf)) then
      allocate(sk_tmp(n_sp + 16))
      sk_tmp(1:n_sp) = sk_icsp_buf(1:n_sp)
      call move_alloc(sk_tmp, sk_icsp_buf)
    end if
    sk_icsp_buf(n_sp + 1) = 0
    n_sp_tot = n_sp + 1
    n_icidx_tot = n_pat + 1

    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/Skyline/ICIDX'), n_icidx_tot, sk_icidx_buf(1:n_icidx_tot))
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/Skyline/ICSP'), n_sp_tot, sk_icsp_buf(1:n_sp_tot))
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/Skyline/ICSPRW'), nrow_sky, sk_icsprw)
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/Skyline/IDIA'), nrow_sky, sk_idia)
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/Skyline/IHIGH'), nrow_sky, sk_ihigh)
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/Skyline/ILEFT'), nrow_sky, sk_ileft)
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/Skyline/IRIGHT'), nrow_sky, sk_iright)
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/Skyline/IROWZ'), n_xs_in, sk_irowz)
    rc2 = gp_h5_write_i32_1d(fid_in, cstr('/Geometry/GeomPreprocess/Skyline/IROWZSA'), int(x_nsa, c_int32_t), sk_irowzsa)
    rc2 = gp_h5_set_attr_i32(fid_in, cstr('Geometry/GeomPreprocess/Skyline'), cstr('NROW'), nrow_sky)

    rc2 = gp_h5_ensure_group(fid_in, cstr('/Geometry/GeomPreprocess/Property Tables'))
    rc2 = gp_h5_ensure_group(fid_in, cstr('/Geometry/Structures/Property Tables'))
    rc2 = gp_h5_set_attr_i32(fid_in, cstr('Geometry/Structures/Property Tables'), cstr('NRCF'), int(nnrc, c_int32_t))
    do s = 1, x_nrcf
      i = x_rcf_node(s)
      tbl_name = ' '
      do rr2 = 1, n_h5_st
        if (st_snn(rr2) == i) then; tbl_name = trim(st_grp(rr2)); exit; end if
      end do
      if (len_trim(tbl_name) == 0 .and. i >= 1 .and. i <= n_nodes) then
        tbl_name = trim(nd_riv(i)) // ', ' // trim(nd_rch(i)) // ' (' // trim(nd_rs(i)) // ')'
      end if
      if (len_trim(tbl_name) > 0 .and. x_rcf_ninfo(s) > 0 .and. x_rcf_nvals(s) > 0) then
        tbl_path = '/Geometry/Structures/Property Tables/' // trim(tbl_name)
        rc2 = gp_h5_ensure_group(fid_in, cstr(trim(tbl_path)))
        allocate(tbl_info(2, x_rcf_ninfo(s)), tbl_vals(2, x_rcf_nvals(s)))
        tbl_info(1:2, 1:x_rcf_ninfo(s)) = int(x_rcf_info(1:2, 1:x_rcf_ninfo(s), s), c_int32_t)
        tbl_vals(1:2, 1:x_rcf_nvals(s)) = x_rcf_vals(1:2, 1:x_rcf_nvals(s), s)
        rc2 = gp_h5_write_i32_2d(fid_in, cstr(trim(tbl_path) // '/Info'), int(x_rcf_ninfo(s), c_int32_t), 2_c_int32_t, tbl_info)
        rc2 = gp_h5_write_f32_2d(fid_in, cstr(trim(tbl_path) // '/Values'), int(x_rcf_nvals(s), c_int32_t), 2_c_int32_t, tbl_vals)
        deallocate(tbl_info, tbl_vals)
      end if
    end do
    call run_missing_structure_htabs(fid_in, is_si_in, MAX_X, x_nxs, x_xs_riv, x_xs_rch, x_xs_rs, &
        x_nse, x_se_sta, x_se_elv, x_mn_sta, x_mn_val, x_nmn, x_nrcf, x_rcf_node, x_ct, x_ex, &
            x_lc, x_nin, x_in_l, x_in_r, x_in_el, x_in_perm, x_lb, x_rb)
    deallocate(sk_cols_cur, sk_cols_prev, sk_icsp_buf, sk_icidx_buf, sa_last_xs, lat_from_xs, lat_to_sa, conn_sa)
    deallocate(x_rcf_node, x_rcf_ninfo, x_rcf_info, x_rcf_nvals, x_rcf_vals, xsec_top_cnt, xsec_max_el)
    deallocate(st_snn, st_type, st_grp, st_ustype, st_dstype, st_ussa, st_dssa)

    deallocate(x_sa_nm, x_con_nm, x_sa_is2d, x_nd_riv, x_nd_rch, x_nd_rs, x_nd_nm, x_nd_typ, x_nd_snet)
    deallocate(x_xs_riv, x_xs_rch, x_xs_rs, x_ll, x_lc, x_lr, x_lb, x_rb, x_ct, x_ex, x_z0, x_dz)
    deallocate(x_cnt, x_nl, x_nc, x_nr, x_pilot, x_nse, x_se_sta, x_se_elv, x_nmn, x_mn_sta, x_mn_val)
    deallocate(x_nin, x_in_l, x_in_r, x_in_el, x_in_perm, x_lev_lon, x_lev_ron, x_lev_lsta, x_lev_lel, x_lev_rsta, x_lev_rel)
    deallocate(x_rch_n1, x_rch_n2, x_rch_riv, x_rch_tosa, x_j_nup, x_j_ndn, x_j_up, x_j_dn, x_j_len)
    deallocate(rc_iust, rc_idst, rc_nnuc, rc_nndc, rc_iruc, rc_irdc, rc_nuc, rc_ndc, rc_qsu, rc_qsd)
    deallocate(sk_icsprw, sk_idia, sk_ihigh, sk_ileft, sk_iright, sk_irowz, sk_irowzsa)
    deallocate(rch_icsu, rch_icsd, xs_riv, xs_rch, xs_rs, xs_nm, len_l, len_c, len_r, lb, rb, contr, expan)
    deallocate(hp_z0, hp_dz, hp_cnt, hp_lob, hp_ch, hp_rob, se_info, mn_info, in_info, se_vals, mn_vals, in_l, in_r, in_el, in_perm)
    deallocate(lev_l_on, lev_r_on, lev_l_sta, lev_l_el, lev_r_sta, lev_r_el, xs_has_pilot, xs_z_pilot, xnn_to_h5)
    deallocate(xsec_info, fd_info, fd_sta, xsec_val, fd_ws, fd_area, fd_conv, fd_sf, fd_vf, fd_tw, fd_wp, cell_info, cell_val)
    deallocate(xp_elv, xp_zstrt, xp_zinc, xp_zmn, xp_pe, xp_pw, xp_slgch, xp_slgv, xp_topp, xp_zob, xp_mft, xp_mst)
    deallocate(nd_riv, nd_rch, nd_rs, nd_nm, nd_typ, nd_snet, node2ics, ics2node, node2ibc, node2nrc)
  end subroutine run_1d_preprocess

  subroutine set_col_attr3(fid_in, path, s1, s2, s3)
    integer(c_int64_t), intent(in) :: fid_in
    character(len=*), intent(in) :: path, s1, s2, s3
    character(kind=c_char) :: buf(96)
    integer :: i, rc2
    buf = ' '
    do i = 1, min(32, len_trim(s1)); buf(i)      = s1(i:i); end do
    do i = 1, min(32, len_trim(s2)); buf(32 + i) = s2(i:i); end do
    do i = 1, min(32, len_trim(s3)); buf(64 + i) = s3(i:i); end do
    rc2 = gp_h5_set_attr_str_1d(fid_in, cstr(path), cstr('Column='), 3_c_int32_t, 32_c_int32_t, buf)
  end subroutine set_col_attr3

  subroutine set_col_attr2(fid_in, path, s1, s2)
    integer(c_int64_t), intent(in) :: fid_in
    character(len=*), intent(in) :: path, s1, s2
    character(kind=c_char) :: buf(64)
    integer :: i, rc2
    buf = ' '
    do i = 1, min(32, len_trim(s1)); buf(i)      = s1(i:i); end do
    do i = 1, min(32, len_trim(s2)); buf(32 + i) = s2(i:i); end do
    rc2 = gp_h5_set_attr_str_1d(fid_in, cstr(path), cstr('Column='), 2_c_int32_t, 32_c_int32_t, buf)
  end subroutine set_col_attr2

  ! Insert both faces of a vertical levee above the surveyed terrain. The
  ! existing panel clipping includes only the inside face up to overtopping.
  subroutine insert_levee_wall(sta, elv, ns, station, crest)
    real(real64), intent(inout) :: sta(:), elv(:)
    integer, intent(inout) :: ns
    real(real64), intent(in) :: station, crest
    real(real64) :: ground, fraction
    integer :: i

    do i = 1, ns - 1
      if (station < sta(i) .or. station > sta(i+1)) cycle
      if (sta(i+1) <= sta(i)) cycle
      fraction = (station - sta(i)) / (sta(i+1) - sta(i))
      ground = elv(i) + fraction * (elv(i+1) - elv(i))
      if (crest <= ground) return
      sta(i+4:ns+3) = sta(i+1:ns)
      elv(i+4:ns+3) = elv(i+1:ns)
      sta(i+1:i+3) = station
      elv(i+1:i+3) = [ground, crest, ground]
      ns = ns + 3
      return
    end do
  end subroutine insert_levee_wall

  subroutine build_xs_pair(idx, unit_sys_in, se_info, se_vals, mn_info, mn_vals, in_info, in_l, in_r, in_el, in_perm, &
      lb_in, rb_in, lev_lon, lev_lsta, lev_lel, lev_ron, lev_rsta, lev_rel, &
      nh_lob, nh_ch, nh_rob, xs_eff, xs_tot)
    integer, intent(in) :: idx
    integer(c_int32_t), intent(in) :: unit_sys_in, se_info(2,*), mn_info(2,*), in_info(2,*), in_perm(*)
    integer(c_int32_t), intent(in) :: nh_lob, nh_ch, nh_rob
    real(c_float), intent(in) :: se_vals(2,*), mn_vals(2,*), in_l(*), in_r(*), in_el(*)
    real(c_float), intent(in) :: lb_in, rb_in
    logical, intent(in) :: lev_lon, lev_ron
    real(real64), intent(in) :: lev_lsta, lev_lel, lev_rsta, lev_rel
    type(gp_xs_t), intent(out) :: xs_eff, xs_tot

    integer :: ns, s0, nm, m0, ni, i0, k, n_records
    real(real64), allocatable :: sta(:), elv(:), ms(:), mn(:)
    type(gp_ineff_box_t), allocatable :: ibox(:)
    real(real64) :: n_l, n_c, n_r, lb64, rb64

    s0 = se_info(1, idx); ns = se_info(2, idx)
    allocate(sta(ns+6), elv(ns+6))
    do k = 1, ns
      sta(k) = real(se_vals(1, s0 + k), real64)
      elv(k) = real(se_vals(2, s0 + k), real64)
    end do
    if (lev_lon) call insert_levee_wall(sta, elv, ns, lev_lsta, lev_lel)
    if (lev_ron) call insert_levee_wall(sta, elv, ns, lev_rsta, lev_rel)
    m0 = mn_info(1, idx); n_records = mn_info(2, idx)
    allocate(ms(max(1, n_records)), mn(max(1, n_records)))
    ! Keep the original lookup order, including coincident bank and channel starts.
    nm = 0
    do k = 1, n_records
      if (.not. ieee_is_finite(mn_vals(1,m0+k)) .and. mn_vals(2,m0+k) <= 0.0_c_float) cycle
      nm = nm + 1
      ms(nm) = real(mn_vals(1, m0 + k), real64)
      mn(nm) = real(mn_vals(2, m0 + k), real64)
    end do
    ! Only zero-width entries can inherit another panel's n. Do this before
    ! init_gp_xs applies its numeric floor to the roughness coefficients.
    if (nm > 1 .and. ns > 0) then
      if (abs(ms(nm) - sta(ns)) <= 1.0e-9_real64 .and. .not. (mn(nm) > 0.0_real64)) mn(nm) = mn(nm-1)
      do k = nm - 1, 1, -1
        if (abs(ms(k) - ms(k+1)) <= 1.0e-9_real64 .and. .not. (mn(k) > 0.0_real64)) mn(k) = mn(k+1)
      end do
    end if
    if ((n_records > 0 .and. nm == 0) .or. .not. all(ieee_is_finite(ms(:nm))) .or. &
        .not. all(ieee_is_finite(mn(:nm))) .or. any(mn(:nm) <= 0.0_real64)) then
      write(*,'(A,I0)') 'INVALID_MANNING_SECTION=', idx
      stop 1
    end if
    lb64 = real(lb_in, real64); rb64 = real(rb_in, real64)
    n_l = 0.035_real64; n_c = 0.035_real64; n_r = 0.035_real64
    if (nm > 0) then
      n_l = mn(1); n_c = mn(1); n_r = mn(1)
      do k = 1, nm
        if (ms(k) <= lb64 + 1.0e-6_real64) n_c = mn(k)
        if (ms(k) <= rb64 + 1.0e-6_real64) n_r = mn(k)
      end do
    end if
    ni = in_info(2, idx); i0 = in_info(1, idx)
    if (ni > 0) then
      allocate(ibox(ni))
      do k = 1, ni
        ibox(k)%sta_l = real(in_l(i0 + k), real64)
        ibox(k)%sta_r = real(in_r(i0 + k), real64)
        ibox(k)%trig_el = real(in_el(i0 + k), real64)
        ibox(k)%is_perm = (in_perm(i0 + k) /= 0)
      end do
      call init_gp_xs(xs_eff, 'XS', unit_sys_in, ns, sta, elv, lb64, rb64, n_l, n_c, n_r, &
          n_mann=nm, mann_sta=ms, mann_n=mn, &
          levee_l_on=lev_lon, levee_l_sta=lev_lsta, levee_l_el=lev_lel, &
          levee_r_on=lev_ron, levee_r_sta=lev_rsta, levee_r_el=lev_rel, &
          n_ineff=ni, ineff=ibox, n_horiz_lob=max(1,int(nh_lob)), n_horiz_ch=max(1,int(nh_ch)), n_horiz_rob=max(1,int(nh_rob)))
      deallocate(ibox)
    else
      call init_gp_xs(xs_eff, 'XS', unit_sys_in, ns, sta, elv, lb64, rb64, n_l, n_c, n_r, &
          n_mann=nm, mann_sta=ms, mann_n=mn, &
          levee_l_on=lev_lon, levee_l_sta=lev_lsta, levee_l_el=lev_lel, &
          levee_r_on=lev_ron, levee_r_sta=lev_rsta, levee_r_el=lev_rel, &
          n_horiz_lob=max(1,int(nh_lob)), n_horiz_ch=max(1,int(nh_ch)), n_horiz_rob=max(1,int(nh_rob)))
    end if
    call init_gp_xs(xs_tot, 'XS', unit_sys_in, ns, sta, elv, lb64, rb64, n_l, n_c, n_r, &
        n_mann=nm, mann_sta=ms, mann_n=mn, &
        levee_l_on=lev_lon, levee_l_sta=lev_lsta, levee_l_el=lev_lel, &
        levee_r_on=lev_ron, levee_r_sta=lev_rsta, levee_r_el=lev_rel, &
        n_horiz_lob=max(1,int(nh_lob)), n_horiz_ch=max(1,int(nh_ch)), n_horiz_rob=max(1,int(nh_rob)))
    deallocate(sta, elv, ms, mn)
  end subroutine build_xs_pair

end program ras_geom_preprocess
