module bfile_parser
  use iso_c_binding
  use iso_fortran_env, only: real64, real32, int32
  use unsteady_hdf5_mod
  implicit none

  integer, parameter :: MAX_BC = 256
  integer, parameter :: MAX_GW = 128
  integer, parameter :: MAX_INIT_Q = 1024
  integer, parameter :: MAX_INIT_SA = 256
  integer, parameter :: MAX_INIT_RRR = 64
  integer, parameter :: MAX_HYD_LOCS = 2048
  integer, parameter :: MAX_NAVDAM = 32
  integer, parameter :: MAX_RULE_SETS = 32
  integer, parameter :: MAX_RULE_OPS = 64
  integer, parameter :: MAX_RULE_GATES = 32
  integer, parameter :: MAX_PUMP_1D = 32
  integer, parameter :: MAX_PUMPS_PER_STA = 16
  integer, parameter :: MAX_PUMP_HQ = 32
  integer, parameter :: MAX_MODPULS = 512

  type :: nav_dam_t
    character(len=32) :: river = ' '
    character(len=32) :: reach = ' '
    character(len=16) :: rs = ' '
    character(len=32) :: hinge_river = ' '
    character(len=32) :: hinge_reach = ' '
    character(len=16) :: hinge_rs = ' '
    integer :: monitor_node = 0, monitor_xs = 0
    integer :: hinge_node = 0
    integer :: hinge_xs = 0
    logical :: has_hp_cp = .false.
    logical :: has_min_cp = .false.
    logical :: has_max_cp = .false.
    ! Control point fields: nine descending levels followed by six flow parameters.
    real(real64) :: hp_z(15) = 0.0d0
    real(real64) :: min_z(15) = 0.0d0
    real(real64) :: max_z(15) = 0.0d0
    real(real64) :: target_z = 0.0d0
    real(real64) :: interval_sec = 0.0d0, rapid_sec = 0.0d0, initial_sec = 0.0d0
    real(real64) :: last_change = 0.0d0, min_open = 0.0d0
    real(real64) :: hinge_volume = 0.0d0, previous_pool = 0.0d0
    real(real64), allocatable :: limits(:,:)
    real(real64) :: open_rate = 0.5d0
    real(real64) :: close_rate = 0.5d0
    real(real64) :: max_open = 0.0d0
    real(real64) :: cur_open = 0.0d0
    integer :: str_idx = 0
  end type nav_dam_t

  type :: rule_op_t
    integer :: op_type = 0        ! 2=Get, 3=Set, 4=Branch, 5=Math
    character(len=32) :: var_name = ' '
    character(len=32) :: gate_name = ' '
    character(len=32) :: pump_group = ' '
    character(len=32) :: pump_name = ' '
    character(len=32) :: sim_group = ' '
    character(len=48) :: sim_func = ' '
    character(len=32) :: ref_river = ' '
    character(len=32) :: ref_reach = ' '
    character(len=16) :: ref_rs = ' '
    integer :: ref_xs = 0
    integer :: time_mode = 1
    integer :: branch_type = 0    ! 0=If(1), 1=If(2), 2=ElseIf(1), 3=ElseIf(2), 4=Else, 5=EndIf
    integer :: branch_or = 0      ! 0=AND, 1=OR
    integer :: cmp1 = 0           ! 1=<, 2=<=, 3=>, 4=>=, 5===, 6=/=
    integer :: cmp2 = 0
    integer :: n_expr = 0
    real(real64) :: expr_coef(4) = 1.0d0
    character(len=32) :: expr_var(4) = ' '
    real(real64) :: expr_const(4) = 0.0d0
  end type rule_op_t

  type :: rule_set_t
    integer :: target_kind = 0    ! 1=Inline Gate, 2=Pump Station
    character(len=32) :: river = ' '
    character(len=32) :: reach = ' '
    character(len=16) :: rs = ' '
    character(len=32) :: pump_sta = ' '
    integer :: str_idx = 0
    integer :: pump_idx = 0
    integer :: n_ops = 0
    type(rule_op_t) :: ops(MAX_RULE_OPS)
  end type rule_set_t

  type :: rule_gate_t
    character(len=32) :: river = ' '
    character(len=32) :: reach = ' '
    character(len=16) :: rs = ' '
    character(len=32) :: gate_name = ' '
    real(real64) :: open_rate = 0.5d0
    real(real64) :: close_rate = 0.5d0
    real(real64) :: max_open = 10.0d0
    real(real64) :: min_open = 0.0d0
    real(real64) :: init_open = 0.0d0
    real(real64) :: cur_open = 0.0d0
    real(real64) :: target_open = 0.0d0
    integer :: gg_idx = 0
  end type rule_gate_t

  type :: pump_sta_1d_t
    character(len=32) :: name = ' '
    character(len=32) :: from_riv = ' '
    character(len=32) :: from_rch = ' '
    character(len=16) :: from_rs = ' '
    character(len=32) :: to_riv = ' '
    character(len=32) :: to_rch = ' '
    character(len=16) :: to_rs = ' '
    integer :: xs_from = 0
    integer :: xs_to = 0
    character(len=32) :: group_name = ' '
    integer :: n_pumps = 0
    character(len=32) :: pump_names(MAX_PUMPS_PER_STA) = ' '
    real(real64) :: ws_on(MAX_PUMPS_PER_STA) = 1.0d9
    real(real64) :: ws_off(MAX_PUMPS_PER_STA) = -1.0d9
    logical :: is_on(MAX_PUMPS_PER_STA) = .false.
    integer :: force_mode(MAX_PUMPS_PER_STA) = -1 ! -1=auto WSEL, 0=forced off, 1=forced on
    integer :: n_hq = 0
    real(real64) :: hq_head(MAX_PUMP_HQ) = 0.0d0
    real(real64) :: hq_flow(MAX_PUMP_HQ) = 0.0d0
  end type pump_sta_1d_t

  type :: modpuls_rc_t
    character(len=32) :: river = ' '
    character(len=32) :: reach = ' '
    character(len=16) :: rs = ' '
    integer :: xs_idx = 0
    integer :: n_pts = 0
    real(real64), allocatable :: q_pts(:)
    real(real64), allocatable :: z_pts(:)
  end type modpuls_rc_t

  integer, parameter :: BC_FLOW_US    = 1
  integer, parameter :: BC_STAGE      = 2
  integer, parameter :: BC_NORMAL_D   = 3
  integer, parameter :: BC_RATING     = 4
  integer, parameter :: BC_LAT_INFLOW = 5
  integer, parameter :: BC_OUTLET_TS  = 6
  integer, parameter :: BC_GATE_TS    = 7
  integer, parameter :: BC_2D_FLOW    = 8
  integer, parameter :: BC_2D_STAGE   = 9
  integer, parameter :: BC_2D_NORMAL  = 10
  integer, parameter :: BC_2D_RATING  = 11
  integer, parameter :: BC_PRECIP     = 12
  integer, parameter :: BC_OUTLET_RC  = 13

  type :: sim_params_t
    character(len=256) :: proj_dir = ' '
    character(len=128) :: proj_name = ' '
    character(len=128) :: plan_ext = ' '
    character(len=128) :: proj_title = 'HEC-RAS Project'
    character(len=128) :: plan_title = 'Unsteady Plan'
    character(len=64)  :: short_id = 'Plan'
    character(len=32)  :: units = 'US Customary'
    logical :: is_si = .false.
    logical :: is_2d_only = .false.
    logical :: active_breach = .false.
    logical :: write_hdf5 = .true.
    logical :: write_dss = .false.
    character(len=32) :: start_str = '01Jan2000 0000'
    character(len=32) :: end_str   = '01Jan2000 0100'
    real(real64) :: start_jdn = 2451544.5d0
    real(real64) :: end_jdn   = 2451544.5416667d0
    real(real64) :: total_sec = 3600.0d0
    real(real64) :: dt_sec = 60.0d0
    real(real64) :: out_dt_sec = 3600.0d0
    real(real64) :: inst_dt_sec = 3600.0d0
    real(real64) :: map_dt_sec = 3600.0d0
    integer :: n_warmup = 0
    real(real64) :: theta = 1.0d0
    real(real64) :: theta_warmup = 1.0d0
    integer :: max_iter = 20
    integer :: fric_method = 2
    logical :: reduce_inertia = .false.
    real(real64) :: froude_limit = 0.8d0
    integer :: froude_power = 4
    real(real64) :: dz_tol = 0.02d0
    real(real64) :: dzsa_tol = 0.02d0
    integer :: eq_set_2d = 0       ! 0=DWE, 1=SWE-ELM, 2=SWE-EM
    integer :: max_iter_2d = 20
    real(real64) :: ws_tol_2d = 0.01d0
    real(real64) :: vol_tol_2d = 0.01d0
    real(real64) :: theta_2d = 1.0d0
    integer :: turb_form_2d = 0    ! 0=None, 1=NonConservative, 2=Conservative
    real(real64) :: eddy_long_2d = 0.3d0
    real(real64) :: eddy_trans_2d = 0.1d0
    real(real64) :: smag_c_2d = 0.05d0
    integer :: coriolis_2d = 0
    real(real64) :: lat_deg_2d = 0.0d0
    real(real64) :: ic_time_2d_hr = 0.0d0
    real(real64) :: ic_time_2d_pfile_hr = 0.0d0
    real(real64) :: ramp_frac_2d = 0.1d0
    real(real64) :: g_acc = 32.174d0
    real(real64) :: vol_div = 43560.0d0  ! acre-ft for US, 1000 m3 for SI
    character(len=512) :: dss_file = ' '
    character(len=512) :: geom_path = ' '
    integer :: n_init_q = 0
    integer :: init_q_xs(MAX_INIT_Q) = 0
    real(real64) :: init_q_val(MAX_INIT_Q) = 0.0d0
    integer :: n_init_sa = 0
    character(len=32) :: init_sa_name(MAX_INIT_SA) = ' '
    real(real64) :: init_sa_z(MAX_INIT_SA) = 0.0d0
    integer :: n_hyd_locs = 0
    integer :: hyd_locs(MAX_HYD_LOCS) = 0
    ! Non-Newtonian / Lava flags
    integer :: non_newt_method = 0
    real(real64) :: cv_conc = 0.0d0
    real(real64) :: yield_stress = 0.0d0
    real(real64) :: viscosity_k = 0.0d0
    integer :: lava_active = 0
    ! Initial RRR Elevations (from .uNN)
    integer :: n_init_rrr = 0
    character(len=32) :: init_rrr_riv(MAX_INIT_RRR) = ' '
    character(len=32) :: init_rrr_rch(MAX_INIT_RRR) = ' '
    character(len=16) :: init_rrr_rs(MAX_INIT_RRR) = ' '
    real(real64) :: init_rrr_z(MAX_INIT_RRR) = 0.0d0
    ! U1 Navigation Dams (from .bNN and/or .uNN)
    integer :: n_nav_dams = 0
    type(nav_dam_t), allocatable :: nav_dams(:)
    ! U2 Rule Operations & Rule Gate Data (from .uNN) + 1D Pump Stations (from .gNN)
    integer :: n_rule_sets = 0
    type(rule_set_t), allocatable :: rule_sets(:)
    integer :: n_rule_gates = 0
    type(rule_gate_t), allocatable :: rule_gates(:)
    integer :: n_pumps_1d = 0
    type(pump_sta_1d_t), allocatable :: pumps_1d(:)
    ! U4 Modified Puls Routing Rating Curves (from .gNN)
    logical :: use_modpuls = .false.
    integer :: n_modpuls = 0
    type(modpuls_rc_t), allocatable :: modpuls_rcs(:)
  end type sim_params_t

  type :: hydro_bc_t
    integer :: kind = 0
    integer :: xs_idx = 0
    character(len=32) :: river = ' '
    character(len=32) :: reach = ' '
    character(len=16) :: rs = ' '
    character(len=32) :: area2d = ' '
    character(len=64) :: bcline = ' '
    real(real64) :: slope = 0.001d0
    real(real64) :: dt_bc_sec = 3600.0d0
    integer :: n_pts = 0
    real(real64), allocatable :: t_sec(:)
    real(real64), allocatable :: vals(:)
    character(len=256) :: dss_file = ' '
    character(len=256) :: dss_path = ' '
    logical :: use_dss = .false.
    logical :: use_init_stage = .false.
    logical :: tw_check = .true.
  end type hydro_bc_t

  type :: gw_link_t
    integer :: kind = 1        ! 1=SA-to-GW or XS-to-GW, 2=SA-to-SA
    integer :: sa_idx = 0
    integer :: xs_us = 0
    integer :: xs_ds = 0
    real(real64) :: coeff = 0.0d0
    real(real64) :: gw_elev = 0.0d0
    integer :: n_pts = 0
    real(real64), allocatable :: t_sec(:)
    real(real64), allocatable :: elevs(:)
  end type gw_link_t

contains

  ! Compute the number of integration steps and saved frames together. Every
  ! output interval ends with an exact (possibly shorter) step, including the
  ! last interval. The subtraction of Julian dates introduces sub-ms noise.
  subroutine output_grid(total_sec, requested_interval, base_dt, duration, interval, stride, steps, frames)
    real(real64), intent(in) :: total_sec, requested_interval, base_dt
    real(real64), intent(out) :: duration, interval
    integer, intent(out) :: stride, steps, frames
    real(real64) :: remainder
    duration = max(1.0d0, anint(total_sec))
    interval = min(duration, merge(requested_interval, base_dt, requested_interval > 0.0d0))
    ! Roundoff in a nominally integral ratio must not create an extra step.
    frames = 1 + max(1, ceiling((duration - 4*spacing(duration)) / interval))
    stride = max(1, ceiling((interval - 4*spacing(interval)) / base_dt))
    remainder = duration - (frames-2)*interval
    steps = (frames-2)*stride + max(1, ceiling((remainder - 4*spacing(duration)) / base_dt))
  end subroutine output_grid

  subroutine integration_step(step, stride, base_dt, duration, interval, t, dt)
    integer, intent(in) :: step, stride
    real(real64), intent(in) :: base_dt, duration, interval
    real(real64), intent(out) :: t, dt
    real(real64) :: start, span
    integer :: offset
    ! On an aligned grid, writing more often must reproduce the same sequence
    ! of times and step sizes, even for decimal steps such as 0.2 seconds.
    if (abs(interval - stride*base_dt) <= 4*spacing(interval)) then
      t = step*base_dt
      dt = base_dt
      if (t > duration + 4*spacing(duration)) dt = duration - (step-1)*base_dt
      if (t >= duration - 4*spacing(duration)) t = duration
      return
    end if
    start = ((step - 1) / stride) * interval
    offset = mod(step - 1, stride)
    span = min(interval, duration - start)
    dt = min(base_dt, span - offset * base_dt)
    t = start + min(span, (offset + 1) * base_dt)
  end subroutine integration_step

  subroutine str_upper(s)
    character(len=*), intent(inout) :: s
    integer :: i, ic
    do i = 1, len(s)
      ic = ichar(s(i:i))
      if (ic >= ichar('a') .and. ic <= ichar('z')) s(i:i) = char(ic - 32)
    end do
  end subroutine str_upper

  subroutine parse_i32_str(s, val, ok)
    ! Pure-Fortran integer parser avoiding MinGW gfortran internal list-directed read bug.
    character(len=*), intent(in) :: s
    integer, intent(out) :: val
    logical, intent(out) :: ok
    integer :: i, n, sgn, d, acc
    logical :: has_digit
    val = 0
    ok = .false.
    n = len_trim(s)
    i = 1
    do while (i <= n)
      if (s(i:i) /= ' ' .and. s(i:i) /= char(9)) exit
      i = i + 1
    end do
    if (i > n) return
    sgn = 1
    if (s(i:i) == '-') then
      sgn = -1; i = i + 1
    else if (s(i:i) == '+') then
      i = i + 1
    end if
    acc = 0
    has_digit = .false.
    do while (i <= n)
      d = ichar(s(i:i)) - ichar('0')
      if (d >= 0 .and. d <= 9) then
        has_digit = .true.
        if (acc <= 200000000) acc = acc * 10 + d
        i = i + 1
      else
        exit
      end if
    end do
    if (.not. has_digit) return
    ! Reject trailing non-whitespace garbage
    do while (i <= n)
      if (s(i:i) /= ' ' .and. s(i:i) /= char(9)) return
      i = i + 1
    end do
    val = sgn * acc
    ok = .true.
  end subroutine parse_i32_str

  subroutine parse_f64_str(s, val, ok)
    ! Pure-Fortran float parser supporting signs, leading decimal points (.01), and E/D exponents.
    character(len=*), intent(in) :: s
    real(real64), intent(out) :: val
    logical, intent(out) :: ok
    integer :: i, n, sgn, esgn, expv, d, n_dig
    real(real64) :: mant, frac_scale
    character(len=1) :: ch
    val = 0.0d0
    ok = .false.
    n = len_trim(s)
    i = 1
    do while (i <= n)
      if (s(i:i) /= ' ' .and. s(i:i) /= char(9)) exit
      i = i + 1
    end do
    if (i > n) return
    sgn = 1
    if (s(i:i) == '-') then
      sgn = -1; i = i + 1
    else if (s(i:i) == '+') then
      i = i + 1
    end if
    mant = 0.0d0
    n_dig = 0
    do while (i <= n)
      d = ichar(s(i:i)) - ichar('0')
      if (d >= 0 .and. d <= 9) then
        mant = mant * 10.0d0 + dble(d)
        n_dig = n_dig + 1
        i = i + 1
      else
        exit
      end if
    end do
    if (i <= n) then
      if (s(i:i) == '.') then
        i = i + 1
        frac_scale = 0.1d0
        do while (i <= n)
          d = ichar(s(i:i)) - ichar('0')
          if (d >= 0 .and. d <= 9) then
            mant = mant + dble(d) * frac_scale
            frac_scale = frac_scale * 0.1d0
            n_dig = n_dig + 1
            i = i + 1
          else
            exit
          end if
        end do
      end if
    end if
    if (n_dig == 0) return
    expv = 0
    esgn = 1
    if (i <= n) then
      ch = s(i:i)
      if (ch == 'e' .or. ch == 'E' .or. ch == 'd' .or. ch == 'D') then
        i = i + 1
        if (i <= n) then
          if (s(i:i) == '-') then
            esgn = -1; i = i + 1
          else if (s(i:i) == '+') then
            i = i + 1
          end if
        end if
        n_dig = 0
        do while (i <= n)
          d = ichar(s(i:i)) - ichar('0')
          if (d >= 0 .and. d <= 9) then
            expv = expv * 10 + d
            n_dig = n_dig + 1
            i = i + 1
          else
            exit
          end if
        end do
        if (n_dig == 0) return
      end if
    end if
    do while (i <= n)
      if (s(i:i) /= ' ' .and. s(i:i) /= char(9)) return
      i = i + 1
    end do
    if (expv > 300) expv = 300
    val = dble(sgn) * mant * (10.0d0 ** (esgn * expv))
    ok = .true.
  end subroutine parse_f64_str

  subroutine parse_line_f64s(line, max_n, vals, n_found)
    character(len=*), intent(in) :: line
    integer, intent(in) :: max_n
    real(real64), intent(out) :: vals(max_n)
    integer, intent(out) :: n_found
    integer :: i, n, t0
    real(real64) :: v
    logical :: ok
    vals = 0.0d0
    n_found = 0
    n = len_trim(line)
    i = 1
    do while (i <= n .and. n_found < max_n)
      do while (i <= n)
        if (line(i:i) /= ' ' .and. line(i:i) /= char(9) .and. line(i:i) /= ',') exit
        i = i + 1
      end do
      if (i > n) exit
      t0 = i
      do while (i <= n)
        if (line(i:i) == ' ' .or. line(i:i) == char(9) .or. line(i:i) == ',') exit
        i = i + 1
      end do
      call parse_f64_str(line(t0:i-1), v, ok)
      if (ok) then
        n_found = n_found + 1
        vals(n_found) = v
      end if
    end do
  end subroutine parse_line_f64s

  subroutine split_path_dir_base(fullpath, dir_part, base_part)
    character(len=*), intent(in) :: fullpath
    character(len=*), intent(out) :: dir_part, base_part
    integer :: i, pos
    pos = 0
    do i = len_trim(fullpath), 1, -1
      if (fullpath(i:i) == '\' .or. fullpath(i:i) == '/') then
        pos = i
        exit
      end if
    end do
    if (pos > 0) then
      dir_part = fullpath(1:pos)
      base_part = fullpath(pos+1:len_trim(fullpath))
    else
      dir_part = ''
      base_part = trim(fullpath)
    end if
  end subroutine split_path_dir_base

  subroutine get_project_prefix(tmp_hdf_path, x_arg, proj_dir, proj_prefix, b_path, p_path, ic_path, bco_path)
    character(len=*), intent(in) :: tmp_hdf_path, x_arg
    character(len=*), intent(out) :: proj_dir, proj_prefix, b_path, p_path, ic_path, bco_path
    character(len=256) :: base, dirp, stem
    character(len=16) :: nn
    integer :: p1, nlen, dot_p, slen, k
    logical :: is_plan_suf

    call split_path_dir_base(tmp_hdf_path, dirp, base)
    proj_dir = dirp

    ! Fallback plan number from x_arg (e.g. 'x01' -> '01', '01' -> '01')
    nn = adjustl(x_arg)
    if (nn(1:1) == 'x' .or. nn(1:1) == 'X') then
      nn = nn(2:)
    end if
    nn = trim(nn)
    if (len_trim(nn) == 0) nn = '01'

    ! Strip .tmp.hdf or .hdf, then parse plan suffix .pNN from stem (pNN can differ from geom xNN!)
    nlen = len_trim(base)
    p1 = index(base(1:nlen), '.tmp.hdf')
    if (p1 == 0) p1 = index(base(1:nlen), '.hdf')
    if (p1 > 1) then
      stem = base(1:p1-1)
    else
      stem = base(1:nlen)
    end if

    slen = len_trim(stem)
    dot_p = index(stem(1:slen), '.', back=.true.)
    is_plan_suf = .false.
    if (dot_p > 1 .and. dot_p <= slen - 2) then
      if (stem(dot_p+1:dot_p+1) == 'p' .or. stem(dot_p+1:dot_p+1) == 'P') then
        is_plan_suf = .true.
        do k = dot_p + 2, slen
          if (stem(k:k) < '0' .or. stem(k:k) > '9') then
            is_plan_suf = .false.
            exit
          end if
        end do
      end if
    end if

    if (is_plan_suf) then
      nn = stem(dot_p+2:slen)
      proj_prefix = stem(1:dot_p-1)
    else
      proj_prefix = trim(stem)
    end if

    b_path   = trim(proj_dir)//trim(proj_prefix)//'.b'//trim(nn)
    p_path   = trim(proj_dir)//trim(proj_prefix)//'.p'//trim(nn)
    ic_path  = trim(proj_dir)//trim(proj_prefix)//'.ic.o'//trim(nn)
    bco_path = trim(proj_dir)//trim(proj_prefix)//'.bco'//trim(nn)
  end subroutine get_project_prefix

  real(real64) function parse_interval_sec(s)
    character(len=*), intent(in) :: s
    character(len=64) :: u
    real(real64) :: v
    integer :: i, num_end
    logical :: ok
    parse_interval_sec = 3600.0d0
    u = adjustl(s)
    call str_upper(u)
    if (len_trim(u) == 0) return
    num_end = 0
    do i = 1, len_trim(u)
      if ((u(i:i) >= '0' .and. u(i:i) <= '9') .or. u(i:i) == '.' .or. u(i:i) == '-') then
        num_end = i
      else
        exit
      end if
    end do
    v = 1.0d0
    if (num_end > 0) then
      call parse_f64_str(u(1:num_end), v, ok)
      if (.not. ok) v = 1.0d0
    end if
    if (index(u, 'SEC') > 0) then
      parse_interval_sec = v
    else if (index(u, 'MIN') > 0) then
      parse_interval_sec = v * 60.0d0
    else if (index(u, 'HOUR') > 0 .or. index(u, 'HR') > 0) then
      parse_interval_sec = v * 3600.0d0
    else if (index(u, 'DAY') > 0) then
      parse_interval_sec = v * 86400.0d0
    else if (index(u, 'MON') > 0) then
      parse_interval_sec = v * 30.0d0 * 86400.0d0
    else if (num_end > 0) then
      parse_interval_sec = v
    end if
    if (parse_interval_sec <= 0.0d0) parse_interval_sec = 60.0d0
  end function parse_interval_sec

  integer function month_str_to_int(mon)
    character(len=3), intent(in) :: mon
    character(len=3) :: m
    m = mon
    call str_upper(m)
    select case (m)
    case ('JAN'); month_str_to_int = 1
    case ('FEB'); month_str_to_int = 2
    case ('MAR'); month_str_to_int = 3
    case ('APR'); month_str_to_int = 4
    case ('MAY'); month_str_to_int = 5
    case ('JUN'); month_str_to_int = 6
    case ('JUL'); month_str_to_int = 7
    case ('AUG'); month_str_to_int = 8
    case ('SEP'); month_str_to_int = 9
    case ('OCT'); month_str_to_int = 10
    case ('NOV'); month_str_to_int = 11
    case ('DEC'); month_str_to_int = 12
    case default; month_str_to_int = 1
    end select
  end function month_str_to_int

  real(real64) function ymd_to_jdn(y, m, d)
    integer, intent(in) :: y, m, d
    integer :: a, yy, mm, j
    a = (14 - m) / 12
    yy = y + 4800 - a
    mm = m + 12 * a - 3
    j = d + (153*mm + 2)/5 + 365*yy + yy/4 - yy/100 + yy/400 - 32045
    ymd_to_jdn = dble(j) - 0.5d0
  end function ymd_to_jdn

  subroutine jdn_to_ymd(jdn_in, y, m, d, hh, mm, ss, millis)
    real(real64), intent(in) :: jdn_in
    integer, intent(out) :: y, m, d, hh, mm, ss
    integer, optional, intent(out) :: millis
    real(real64) :: f
    integer :: j, l, n, i, k, rem, day_ms
    ! Round once to native timestamp precision before splitting the calendar
    ! fields. A subsecond step must not advance a clock rule to the next second.
    f = jdn_in + 0.5d0
    j = floor(f)
    day_ms = nint((f - dble(j)) * 86400000.0d0)
    if (day_ms >= 86400000) then
      j = j + 1
      day_ms = day_ms - 86400000
    end if
    if (present(millis)) millis = mod(day_ms, 1000)
    rem = day_ms / 1000
    hh = rem / 3600
    mm = mod(rem, 3600) / 60
    ss = mod(rem, 60)

    l = j + 68569
    n = (4 * l) / 146097
    l = l - (146097 * n + 3) / 4
    i = (4000 * (l + 1)) / 1461001
    l = l - (1461 * i) / 4 + 31
    k = (80 * l) / 2447
    d = l - (2447 * k) / 80
    l = k / 11
    m = k + 2 - 12 * l
    y = 100 * (n - 49) + i + l
  end subroutine jdn_to_ymd

  real(real64) function parse_ras_datetime(dt_str)
    character(len=*), intent(in) :: dt_str
    character(len=64) :: s
    integer :: dd, m, yyyy, hh, mm, cpos, l
    logical :: ok
    character(len=3) :: mon
    character(len=3), parameter :: mnames(12) = &
      (/'JAN','FEB','MAR','APR','MAY','JUN','JUL','AUG','SEP','OCT','NOV','DEC'/)
    parse_ras_datetime = ymd_to_jdn(2000, 1, 1)
    s = adjustl(dt_str)
    l = len_trim(s)
    if (l < 9) return
    call parse_i32_str(s(1:2), dd, ok)
    if (.not. ok) return
    mon = s(3:5)
    m = month_str_to_int(mon)
    call parse_i32_str(s(6:9), yyyy, ok)
    if (.not. ok) return
    hh = 0; mm = 0
    ! Find time after space or comma
    cpos = 10
    do while (cpos <= l)
      if (s(cpos:cpos) /= ' ' .and. s(cpos:cpos) /= ',') exit
      cpos = cpos + 1
    end do
    if (cpos + 3 <= l) then
      if (index(s(cpos:l), ':') > 0) then
        call parse_i32_str(s(cpos:cpos+1), hh, ok)
        if (.not. ok) hh = 0
        if (cpos+4 <= l) then
          call parse_i32_str(s(cpos+3:cpos+4), mm, ok)
          if (.not. ok) mm = 0
        end if
      else
        call parse_i32_str(s(cpos:cpos+1), hh, ok)
        if (.not. ok) hh = 0
        call parse_i32_str(s(cpos+2:cpos+3), mm, ok)
        if (.not. ok) mm = 0
      end if
    end if
    parse_ras_datetime = ymd_to_jdn(yyyy, m, dd) + (dble(hh)*3600.0d0 + dble(mm)*60.0d0) / 86400.0d0
  end function parse_ras_datetime

  subroutine format_ras_timestamp(jdn, ts19, ts22)
    real(real64), intent(in) :: jdn
    character(len=19), intent(out) :: ts19
    character(len=22), intent(out) :: ts22
    integer :: y, m, d, hh, mm, ss, millis
    character(len=3), parameter :: mnames(12) = &
      (/'Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'/)
    call jdn_to_ymd(jdn, y, m, d, hh, mm, ss, millis)
    if (m < 1 .or. m > 12) m = 1
    write(ts19, '(I2.2,A3,I4.4,1X,I2.2,":",I2.2,":",I2.2)') d, mnames(m), y, hh, mm, ss
    write(ts22, '(A,":",I3.3)') trim(ts19), millis
  end subroutine format_ras_timestamp

  subroutine read_fixed8_reals(iu, nvals, vals)
    integer, intent(in) :: iu, nvals
    real(real64), intent(out) :: vals(nvals)
    character(len=256) :: line
    character(len=8) :: fld
    integer :: cnt, k, ios, l
    logical :: ok
    cnt = 0
    vals = 0.0d0
    do while (cnt < nvals)
      read(iu, '(A)', iostat=ios) line
      if (ios /= 0) exit
      l = len_trim(line)
      if (l == 0) cycle
      do k = 1, 73, 8
        if (k > l) exit
        if (cnt >= nvals) exit
        fld = line(k:min(k+7, l))
        if (len_trim(fld) == 0) cycle
        cnt = cnt + 1
        call parse_f64_str(fld, vals(cnt), ok)
        if (.not. ok) vals(cnt) = 0.0d0
      end do
    end do
  end subroutine read_fixed8_reals

  subroutine read_fixed8_ints(iu, nvals, vals)
    integer, intent(in) :: iu, nvals
    integer, intent(out) :: vals(nvals)
    character(len=256) :: line
    character(len=8) :: fld
    integer :: cnt, k, ios, l
    logical :: ok
    cnt = 0
    vals = 0
    do while (cnt < nvals)
      read(iu, '(A)', iostat=ios) line
      if (ios /= 0) exit
      l = len_trim(line)
      if (l == 0) cycle
      do k = 1, 73, 8
        if (k > l) exit
        if (cnt >= nvals) exit
        fld = line(k:min(k+7, l))
        if (len_trim(fld) == 0) cycle
        cnt = cnt + 1
        call parse_i32_str(fld, vals(cnt), ok)
        if (.not. ok) vals(cnt) = 0
      end do
    end do
  end subroutine read_fixed8_ints

  subroutine read_fixed8_pairs(iu, npairs, dt_sec, t_sec, vals)
    integer, intent(in) :: iu, npairs
    real(real64), intent(in) :: dt_sec
    real(real64), intent(out) :: t_sec(npairs), vals(npairs)
    real(real64), allocatable :: flat(:)
    integer :: i
    allocate(flat(2*npairs))
    call read_fixed8_reals(iu, 2*npairs, flat)
    do i = 1, npairs
      t_sec(i) = flat(2*i - 1) * dt_sec
      vals(i)  = flat(2*i)
    end do
    deallocate(flat)
  end subroutine read_fixed8_pairs

  subroutine read_fixed8_rc_pairs(iu, npairs, stages, flows)
    integer, intent(in) :: iu, npairs
    real(real64), intent(out) :: stages(npairs), flows(npairs)
    real(real64), allocatable :: flat(:)
    integer :: i
    allocate(flat(2*npairs))
    call read_fixed8_reals(iu, 2*npairs, flat)
    do i = 1, npairs
      stages(i) = flat(2*i - 1)
      flows(i)  = flat(2*i)
    end do
    deallocate(flat)
  end subroutine read_fixed8_rc_pairs

  real(real64) function eval_gw_ts(gw, t_sec)
    type(gw_link_t), intent(in) :: gw
    real(real64), intent(in) :: t_sec
    integer :: lo, hi, mid
    real(real64) :: w
    if (gw%n_pts <= 0) then
      eval_gw_ts = gw%gw_elev
      return
    end if
    if (gw%n_pts == 1 .or. t_sec <= gw%t_sec(1)) then
      eval_gw_ts = gw%elevs(1)
      return
    end if
    if (t_sec >= gw%t_sec(gw%n_pts)) then
      eval_gw_ts = gw%elevs(gw%n_pts)
      return
    end if
    lo = 1; hi = gw%n_pts
    do while (hi - lo > 1)
      mid = (lo + hi) / 2
      if (gw%t_sec(mid) <= t_sec) then
        lo = mid
      else
        hi = mid
      end if
    end do
    if (gw%t_sec(hi) > gw%t_sec(lo)) then
      w = (t_sec - gw%t_sec(lo)) / (gw%t_sec(hi) - gw%t_sec(lo))
      eval_gw_ts = gw%elevs(lo) * (1.0d0 - w) + gw%elevs(hi) * w
    else
      eval_gw_ts = gw%elevs(lo)
    end if
  end function eval_gw_ts

  real(real64) function eval_ts(bc, t_sec)
    type(hydro_bc_t), intent(in) :: bc
    real(real64), intent(in) :: t_sec
    integer :: lo, hi, mid
    real(real64) :: w
    if (bc%n_pts <= 0) then
      eval_ts = 0.0d0
      return
    end if
    if (bc%n_pts == 1 .or. t_sec <= bc%t_sec(1)) then
      eval_ts = bc%vals(1)
      return
    end if
    if (t_sec >= bc%t_sec(bc%n_pts)) then
      eval_ts = bc%vals(bc%n_pts)
      return
    end if
    lo = 1; hi = bc%n_pts
    do while (hi - lo > 1)
      mid = (lo + hi) / 2
      if (bc%t_sec(mid) <= t_sec) then
        lo = mid
      else
        hi = mid
      end if
    end do
    if (bc%t_sec(hi) > bc%t_sec(lo)) then
      w = (t_sec - bc%t_sec(lo)) / (bc%t_sec(hi) - bc%t_sec(lo))
      eval_ts = (1.0d0 - w) * bc%vals(lo) + w * bc%vals(hi)
    else
      eval_ts = bc%vals(lo)
    end if
  end function eval_ts

  real(real64) function eval_rating_curve(bc, z_val)
    type(hydro_bc_t), intent(in) :: bc
    real(real64), intent(in) :: z_val
    integer :: i
    real(real64) :: w
    ! t_sec stores stages, vals stores flows
    if (bc%n_pts <= 0) then
      eval_rating_curve = 0.0d0; return
    end if
    if (z_val <= bc%t_sec(1)) then
      eval_rating_curve = bc%vals(1); return
    end if
    if (z_val >= bc%t_sec(bc%n_pts)) then
      eval_rating_curve = bc%vals(bc%n_pts); return
    end if
    do i = 1, bc%n_pts - 1
      if (z_val <= bc%t_sec(i+1)) then
        if (bc%t_sec(i+1) > bc%t_sec(i)) then
          w = (z_val - bc%t_sec(i)) / (bc%t_sec(i+1) - bc%t_sec(i))
          eval_rating_curve = (1.0d0 - w) * bc%vals(i) + w * bc%vals(i+1)
        else
          eval_rating_curve = bc%vals(i)
        end if
        return
      end if
    end do
    eval_rating_curve = bc%vals(bc%n_pts)
  end function eval_rating_curve

  subroutine parse_eq_val(line, rhs)
    character(len=*), intent(in) :: line
    character(len=*), intent(out) :: rhs
    integer :: eqp
    eqp = index(line, '=')
    if (eqp > 0) then
      rhs = adjustl(line(eqp+1:len_trim(line)))
    else
      rhs = ''
    end if
  end subroutine parse_eq_val

  subroutine parse_comma_fields(line, maxf, fields, nf)
    character(len=*), intent(in) :: line
    integer, intent(in) :: maxf
    character(len=*), intent(out) :: fields(maxf)
    integer, intent(out) :: nf
    integer :: i, s, l
    nf = 0
    fields = ' '
    l = len_trim(line)
    s = 1
    do i = 1, l + 1
      if (i > l) then
        nf = nf + 1
        if (nf <= maxf .and. s <= l) fields(nf) = adjustl(trim(line(s:l)))
      else if (line(i:i) == ',') then
        nf = nf + 1
        if (nf <= maxf .and. i > s) fields(nf) = adjustl(trim(line(s:i-1)))
        s = i + 1
      end if
      if (nf >= maxf) exit
    end do
  end subroutine parse_comma_fields

  subroutine parse_kv_field(body, key, val, found)
    !! Extract comma-delimited Key=Value from a HEC-RAS Rule Operation / Rule Expression line.
    character(len=*), intent(in) :: body, key
    character(len=*), intent(out) :: val
    logical, intent(out) :: found
    character(len=64) :: pat
    integer :: p, p_end, lb, lp, cpos
    val = ' '
    found = .false.
    lb = len_trim(body)
    pat = trim(key)//'='
    lp = len_trim(pat)
    if (lb < lp .or. lp <= 1) return
    p = 1
    do while (p <= lb - lp + 1)
      if (body(p:p+lp-1) == pat(1:lp)) then
        if (p == 1) then
          found = .true.
        else if (body(p-1:p-1) == ',') then
          found = .true.
        end if
        if (found) then
          p_end = p + lp
          cpos = index(body(p_end:lb), ',')
          if (cpos > 0) then
            val = adjustl(trim(body(p_end:p_end+cpos-2)))
          else
            val = adjustl(trim(body(p_end:lb)))
          end if
          return
        end if
      end if
      p = p + 1
    end do
  end subroutine parse_kv_field

  subroutine split_fixed_rrr(s, riv, rch, rs)
    !! Split fixed-width 16+16+8 HEC-RAS River/Reach/RS header string (e.g. from .bNN).
    character(len=*), intent(in) :: s
    character(len=*), intent(out) :: riv, rch, rs
    integer :: l
    riv = ' '; rch = ' '; rs = ' '
    l = len_trim(s)
    if (l >= 33) then
      riv = adjustl(trim(s(1:16)))
      rch = adjustl(trim(s(17:32)))
      rs  = adjustl(trim(s(33:min(l, 48))))
    else if (l > 0) then
      riv = adjustl(trim(s(1:min(l, 16))))
      if (l > 16) rch = adjustl(trim(s(17:min(l, 32))))
    end if
  end subroutine split_fixed_rrr

  logical function str_ieq(a, b)
    character(len=*), intent(in) :: a, b
    character(len=64) :: ua, ub
    ua = adjustl(trim(a))
    ub = adjustl(trim(b))
    call str_upper(ua)
    call str_upper(ub)
    str_ieq = (trim(ua) == trim(ub))
  end function str_ieq

  ! A plan can retain breach records for a different geometry. Only
  ! disregard an absent target after reading an identifiable geometry.
  logical function breach_target_present(path, target) result(found)
    character(len=*), intent(in) :: path, target(:)
    character(len=512) :: record, value
    character(len=64) :: parts(5)
    integer :: unit, ios, count, kind
    real(real64) :: sta, wanted
    logical :: reach, known, ok, numeric
    found = .true.
    if (len_trim(target(5)) == 0 .and. any(len_trim(target(1:3)) == 0)) return
    open(newunit=unit, file=trim(path), status='old', action='read', iostat=ios)
    if (ios /= 0) return
    reach = .false.
    known = .false.
    call parse_f64_str(target(3), wanted, numeric)
    do
      read(unit,'(A)',iostat=ios) record
      if (ios /= 0) then
        found = .not. (is_iostat_end(ios) .and. known)
        exit
      end if
      if (index(record, 'Connection=') == 1) then
        call parse_eq_val(record, value)
        call parse_comma_fields(value, size(parts), parts, count)
        if (len_trim(parts(1)) == 0) exit
        known = .true.
        if (str_ieq(parts(1),target(5))) exit
      else if (index(record, 'River Reach=') == 1) then
        call parse_eq_val(record, value)
        call parse_comma_fields(value, size(parts), parts, count)
        if (count < 2) exit
        reach = str_ieq(parts(1),target(1)) .and. str_ieq(parts(2),target(2))
      else if (index(record, 'Type RM Length L Ch R =') == 1) then
        call parse_eq_val(record, value)
        call parse_comma_fields(value, size(parts), parts, count)
        call parse_i32_str(parts(1), kind, ok)
        if (.not. ok .or. count < 2) exit
        known = .true.
        if (.not. reach .or. (kind /= 5 .and. kind /= 6)) cycle
        if (str_ieq(parts(2),target(3))) exit
        call parse_f64_str(parts(2), sta, ok)
        if (ok .and. numeric) then
          if (abs(sta-wanted) < 1.0d-7) exit
        end if
      end if
    end do
    close(unit)
  end function breach_target_present

  subroutine load_unsteady_inputs(fid, tmp_hdf_path, x_arg, params, bcs, nbc, gws, ngw)
    integer(c_int32_t), intent(in) :: fid
    character(len=*), intent(in) :: tmp_hdf_path, x_arg
    type(sim_params_t), intent(out) :: params
    type(hydro_bc_t), intent(out) :: bcs(MAX_BC)
    integer, intent(out) :: nbc
    type(gw_link_t), intent(out) :: gws(MAX_GW)
    integer, intent(out) :: ngw

    character(len=512) :: proj_dir, proj_prefix, b_path, p_path, ic_path, bco_path, u_path, g_path
    character(len=512) :: line, line2, line3, rhs, uline
    character(len=64)  :: tmpstr, flow_ext, geom_ext, fields(12)
    character(len=32)  :: nd_riv, nd_rch, nd_rs, gt_name
    integer :: iu, ios, rc, i, j, n, np, n2, n3, n4, k, nf, ival, nd_idx
    integer :: n_q_hdr, n_h_hdr, n_gw_hdr, nt, lat_node, nd_count, nd_limit, nd_cp, nd_node
    real(real64) :: rval, dt_hyd, tok4(4), nd_fields(10), nd_targets(15)
    integer, allocatable :: ivals(:)
    real(real64), allocatable :: rvals(:)
    logical :: ex, ok, has_map_dt, has_h5_ic_time, has_h5_eq_set

    nbc = 0
    ngw = 0
    flow_ext = ' '
    geom_ext = ' '
    has_map_dt = .false.
    has_h5_ic_time = .false.
    has_h5_eq_set = .false.

    call get_project_prefix(tmp_hdf_path, x_arg, proj_dir, proj_prefix, b_path, p_path, ic_path, bco_path)
    params%proj_dir  = proj_dir
    params%proj_name = proj_prefix
    params%plan_ext  = trim(x_arg)

    ! 1. Read HDF5 root & plan attributes
    rc = h5_attr_str(fid, '/', 'Units System', tmpstr)
    if (rc == 0) then
      params%units = trim(tmpstr)
      if (index(tmpstr, 'SI') > 0 .or. index(tmpstr, 'Metric') > 0) then
        params%is_si = .true.
        params%g_acc = 9.80665d0
        params%vol_div = 1000.0d0
      end if
    end if
    rc = h5_attr_str(fid, '/', 'Project Title', tmpstr)
    if (rc == 0 .and. len_trim(tmpstr) > 0) params%proj_title = trim(tmpstr)

    rc = h5_attr_str(fid, 'Plan Data/Plan Parameters', '2D Only', tmpstr)
    if (rc == 0) then
      call str_upper(tmpstr)
      params%is_2d_only = (index(tmpstr, 'TRUE') > 0 .or. trim(tmpstr) == 'T')
    end if
    rc = h5_attr_i32(fid, 'Plan Data/Plan Parameters', '2D Equation Set', ival)
    if (rc == 0 .and. ival >= 0 .and. ival <= 2) then
      params%eq_set_2d = ival
      has_h5_eq_set = .true.
    else
      rc = h5_attr_str(fid, 'Plan Data/Plan Parameters', '2D Equation Set', tmpstr)
      if (rc == 0 .and. len_trim(tmpstr) > 0) then
        call str_upper(tmpstr)
        if (index(tmpstr, 'DIFFUSION') > 0 .or. index(tmpstr, 'DWE') > 0) then
          params%eq_set_2d = 0
          has_h5_eq_set = .true.
        else if (index(tmpstr, 'SWE-EM') > 0 .or. index(tmpstr, 'LOCAL INERTIA') > 0) then
          params%eq_set_2d = 2
          has_h5_eq_set = .true.
        else if (index(tmpstr, 'SWE') > 0 .or. index(tmpstr, 'FULL') > 0 .or. index(tmpstr, 'SHALLOW') > 0) then
          params%eq_set_2d = 1
          has_h5_eq_set = .true.
        end if
      end if
    end if
    rc = h5_attr_i32(fid, 'Plan Data/Plan Parameters', '2D Max Iterations', ival)
    if (rc == 0 .and. ival > 0) params%max_iter_2d = ival
    rc = h5_attr_f64(fid, 'Plan Data/Plan Parameters', '2D WS Max Tolerance', rval)
    if (rc == 0 .and. rval > 0.0d0) params%ws_tol_2d = rval
    rc = h5_attr_f64(fid, 'Plan Data/Plan Parameters', '2D Volume Tolerance', rval)
    if (rc == 0 .and. rval > 0.0d0) params%vol_tol_2d = rval
    rc = h5_attr_f64(fid, 'Plan Data/Plan Parameters', '2D Initial Conditions Time', rval)
    if (rc == 0 .and. rval >= 0.0d0) then
      params%ic_time_2d_hr = rval
      has_h5_ic_time = .true.
    end if
    rc = h5_attr_f64(fid, 'Plan Data/Plan Parameters', '2D Initial Conditions Ramp Up Time (hrs)', rval)
    if (rc == 0 .and. rval >= 0.0d0) then
      params%ic_time_2d_hr = rval
      has_h5_ic_time = .true.
    end if
    rc = h5_attr_f64(fid, 'Plan Data/Plan Parameters', '2D Initial Conditions Ramp Up Fraction', rval)
    if (rc == 0 .and. rval > 0.0d0 .and. rval <= 1.0d0) params%ramp_frac_2d = rval
    rc = h5_attr_f64(fid, 'Plan Data/Plan Parameters', '2D Boundary Condition Ramp Up Fraction', rval)
    if (rc == 0 .and. rval > 0.0d0 .and. rval <= 1.0d0) params%ramp_frac_2d = rval

    rc = h5_attr_str(fid, 'Plan Data/Plan Information', 'Plan Title', tmpstr)
    if (rc == 0 .and. len_trim(tmpstr) > 0) params%plan_title = trim(tmpstr)
    rc = h5_attr_str(fid, 'Plan Data/Plan Information', 'Plan ShortID', tmpstr)
    if (rc == 0 .and. len_trim(tmpstr) > 0) params%short_id = trim(tmpstr)
    rc = h5_attr_str(fid, 'Plan Data/Plan Information', 'Computation Time Step', tmpstr)
    if (rc == 0 .and. len_trim(tmpstr) > 0) params%dt_sec = parse_interval_sec(tmpstr)
    rc = h5_attr_str(fid, 'Plan Data/Plan Information', 'Output Interval', tmpstr)
    if (rc == 0 .and. len_trim(tmpstr) > 0) then
      params%out_dt_sec = parse_interval_sec(tmpstr)
      params%map_dt_sec = params%out_dt_sec
    end if

    ! 2. Parse .pNN file for Flow File= if present
    inquire(file=trim(p_path), exist=ex)
    if (ex) then
      open(newunit=iu, file=trim(p_path), status='old', action='read', iostat=ios)
      if (ios == 0) then
        do
          read(iu, '(A)', iostat=ios) line
          if (ios /= 0) exit
          if (index(line, 'Flow File=') == 1) then
            call parse_eq_val(line, flow_ext)
          else if (index(line, 'Breach Loc=') == 1) then
            call parse_eq_val(line, rhs)
            call parse_comma_fields(rhs, size(fields), fields, nf)
            call str_upper(fields(4))
            select case (trim(adjustl(fields(4))))
            case ('FALSE', 'F', '0')
              cycle
            case ('TRUE', 'T', '1', '-1')
              g_path = trim(proj_dir)//trim(proj_prefix)//'.'//trim(adjustl(geom_ext))
              if (len_trim(geom_ext) == 0 .or. breach_target_present(g_path, fields)) params%active_breach = .true.
            case default
              params%active_breach = .true.
            end select
          else if (index(line, 'Geom File=') == 1) then
            call parse_eq_val(line, geom_ext)
          else if (index(line, 'Computation Interval=') == 1) then
            call parse_eq_val(line, rhs)
            params%dt_sec = parse_interval_sec(rhs)
          else if (index(line, 'Output Interval=') == 1) then
            call parse_eq_val(line, rhs)
            params%out_dt_sec = parse_interval_sec(rhs)
            if (.not. has_map_dt) params%map_dt_sec = params%out_dt_sec
          else if (index(line, 'Instantaneous Interval=') == 1) then
            call parse_eq_val(line, rhs)
            params%inst_dt_sec = parse_interval_sec(rhs)
          else if (index(line, 'Mapping Interval=') == 1) then
            call parse_eq_val(line, rhs)
            params%map_dt_sec = parse_interval_sec(rhs)
            has_map_dt = .true.
          else if (index(line, 'UNET Froude Reduction=') == 1) then
            call parse_eq_val(line, rhs)
            params%reduce_inertia = str_ieq(rhs, 'True') .or. str_ieq(rhs, 'T') .or. &
                                    trim(rhs) == '-1' .or. trim(rhs) == '1'
          else if (index(line, 'UNET Froude Limit=') == 1) then
            call parse_eq_val(line, rhs)
            call parse_f64_str(rhs, rval, ok)
            if (ok .and. rval >= 0.0d0) params%froude_limit = rval
          else if (index(line, 'UNET Froude Power=') == 1) then
            call parse_eq_val(line, rhs)
            call parse_i32_str(rhs, ival, ok)
            if (ok .and. ival > 0) params%froude_power = ival
          else if (index(line, 'UNET D2 Equation=') == 1) then
            call parse_eq_val(line, rhs)
            call parse_i32_str(rhs, ival, ok)
            if (.not. has_h5_eq_set .and. ok .and. ival >= 0 .and. ival <= 2) params%eq_set_2d = ival
          else if (index(line, 'UNET D2 Theta=') == 1) then
            call parse_eq_val(line, rhs)
            call parse_f64_str(rhs, rval, ok)
            if (ok .and. rval >= 0.6d0 .and. rval <= 1.0d0) params%theta_2d = rval
          else if (index(line, 'UNET D2 Turbulence Formulation=') == 1) then
            call parse_eq_val(line, rhs)
            call str_upper(rhs)
            if (index(rhs, 'NONE') > 0) then
              params%turb_form_2d = 0
            else if (index(rhs, 'NON') > 0) then
              params%turb_form_2d = 1
            else if (index(rhs, 'CONSERV') > 0) then
              params%turb_form_2d = 2
            end if
          else if (index(line, 'UNET D2 Eddy Viscosity=') == 1) then
            call parse_eq_val(line, rhs)
            call parse_f64_str(rhs, rval, ok)
            if (ok .and. rval >= 0.0d0) params%eddy_long_2d = rval
          else if (index(line, 'UNET D2 Transverse Eddy Viscosity=') == 1) then
            call parse_eq_val(line, rhs)
            call parse_f64_str(rhs, rval, ok)
            if (ok .and. rval >= 0.0d0) params%eddy_trans_2d = rval
          else if (index(line, 'UNET D2 Smagorinsky Mixing=') == 1) then
            call parse_eq_val(line, rhs)
            call parse_f64_str(rhs, rval, ok)
            if (ok .and. rval >= 0.0d0) params%smag_c_2d = rval
          else if (index(line, 'UNET D2 Coriolis=') == 1) then
            call parse_eq_val(line, rhs)
            call parse_i32_str(rhs, ival, ok)
            if (ok) params%coriolis_2d = ival
          else if (index(line, 'UNET D2 Latitude=') == 1) then
            call parse_eq_val(line, rhs)
            call parse_f64_str(rhs, rval, ok)
            if (ok .and. abs(rval) <= 90.0d0) params%lat_deg_2d = rval
          else if (index(line, 'UNET D2 TotalICTime=') == 1) then
            call parse_eq_val(line, rhs)
            call parse_f64_str(rhs, rval, ok)
            if (ok .and. rval > 0.0d0) then
              params%ic_time_2d_pfile_hr = rval
              if (.not. has_h5_ic_time) params%ic_time_2d_hr = rval
            end if
          else if (index(line, 'UNET D2 RampUpFraction=') == 1) then
            call parse_eq_val(line, rhs)
            call parse_f64_str(rhs, rval, ok)
            if (ok .and. rval > 0.0d0 .and. rval <= 1.0d0) params%ramp_frac_2d = rval
          end if
        end do
        close(iu)
      end if
    end if

    ! 3. Parse .bNN file
    inquire(file=trim(b_path), exist=ex)
    if (ex) then
      open(newunit=iu, file=trim(b_path), status='old', action='read', iostat=ios)
      if (ios == 0) then
        dt_hyd = params%out_dt_sec
        do
          read(iu, '(A)', iostat=ios) line
          if (ios /= 0) exit
          uline = adjustl(line)

          if (index(uline, 'Initial Conditions Flow Information') == 1) then
            read(iu, '(A)', iostat=ios) line
            if (ios == 0) then
              call parse_i32_str(line(1:min(8,len_trim(line))), n, ok)
              if (ok .and. n > 0) then
                n = min(n, MAX_INIT_Q)
                allocate(rvals(2*n))
                call read_fixed8_reals(iu, 2*n, rvals)
                params%n_init_q = n
                do i = 1, n
                  params%init_q_val(i) = rvals(2*i - 1)
                  params%init_q_xs(i)  = nint(rvals(2*i))
                end do
                deallocate(rvals)
              end if
            end if

          else if (index(uline, 'Project Title, Plan Title and Plan ShortID') == 1) then
            read(iu, '(A)', iostat=ios) line; if (ios == 0 .and. len_trim(line) > 0) params%proj_title = trim(adjustl(line))
            read(iu, '(A)', iostat=ios) line; if (ios == 0 .and. len_trim(line) > 0) params%plan_title = trim(adjustl(line))
            read(iu, '(A)', iostat=ios) line; if (ios == 0 .and. len_trim(line) > 0) params%short_id   = trim(adjustl(line))

          else if (index(uline, 'Job Control Information') == 1) then
            do
              read(iu, '(A)', iostat=ios) line
              if (ios /= 0) exit
              if (index(line, '=') == 0) then
                backspace(iu)
                exit
              end if
              call parse_eq_val(line, rhs)
              if (index(line, 'Computation Interval') > 0) then
                params%dt_sec = parse_interval_sec(rhs)
              else if (index(line, 'Instantaneous Profile') > 0) then
                params%inst_dt_sec = parse_interval_sec(rhs)
              else if (index(line, 'Hydrograph Interval') > 0) then
                dt_hyd = parse_interval_sec(rhs)
                params%out_dt_sec = dt_hyd
              else if (index(line, 'Theta Simulation') > 0) then
                call parse_f64_str(rhs, rval, ok); if (ok) params%theta = rval
              else if (index(line, 'Theta Warmup') > 0) then
                call parse_f64_str(rhs, rval, ok); if (ok) params%theta_warmup = rval
              else if (index(line, 'Friction Slope Method') > 0) then
                call parse_i32_str(rhs, ival, ok); if (ok) params%fric_method = ival
              else if (index(line, 'Maximum Iterations') > 0) then
                call parse_i32_str(rhs, ival, ok); if (ok) params%max_iter = ival
              else if (index(line, 'Number Warmup Steps') > 0) then
                call parse_i32_str(rhs, ival, ok); if (ok) params%n_warmup = ival
              else if (index(line, 'DZ Tolerance') > 0 .and. index(line, 'Abort') == 0) then
                call parse_f64_str(rhs, rval, ok); if (ok) params%dz_tol = rval
              else if (index(line, 'DZSA Tolerance') > 0) then
                call parse_f64_str(rhs, rval, ok); if (ok) params%dzsa_tol = rval
              else if (index(line, 'Write HDF5 File') > 0) then
                params%write_hdf5 = (index(rhs, 'T') > 0)
              else if (index(line, 'Write DSS File') > 0) then
                params%write_dss = (index(rhs, 'T') > 0)
                if (params%write_dss) then
                  read(iu, '(A)', iostat=ios) params%dss_file
                end if
              end if
            end do

          else if (index(uline, 'Computational Time Window') == 1) then
            do
              read(iu, '(A)', iostat=ios) line
              if (ios /= 0) exit
              if (index(line, '=') == 0) then
                backspace(iu)
                exit
              end if
              call parse_eq_val(line, rhs)
              if (index(line, 'Start Date/Time') > 0) then
                params%start_str = trim(rhs)
                params%start_jdn = parse_ras_datetime(rhs)
              else if (index(line, 'End Date/Time') > 0) then
                params%end_str = trim(rhs)
                params%end_jdn = parse_ras_datetime(rhs)
              end if
            end do

          else if (index(uline, 'Mixed Flow - Acceleration') == 1) then
            read(iu, '(A)', iostat=ios) line
            if (ios /= 0) exit
            params%reduce_inertia = str_ieq(adjustl(line(1:8)), 'T')
            call parse_i32_str(line(9:16), ival, ok)
            if (ok .and. ival > 0) params%froude_power = ival
            call parse_f64_str(line(17:24), rval, ok)
            if (ok .and. rval >= 0.0d0) params%froude_limit = rval
          else if (index(uline, 'Navigation Dam Data for:') == 1) then
            if (.not. allocated(params%nav_dams)) allocate(params%nav_dams(MAX_NAVDAM))
            if (params%n_nav_dams < MAX_NAVDAM) then
              params%n_nav_dams = params%n_nav_dams + 1
              nd_idx = params%n_nav_dams
              call split_fixed_rrr(uline(26:), nd_riv, nd_rch, nd_rs)
              associate (dam => params%nav_dams(nd_idx))
                dam%river = trim(nd_riv)
                dam%reach = trim(nd_rch)
                dam%rs = trim(nd_rs)
                read(iu, *, iostat=ios) nd_node
                if (ios /= 0) exit
                ! Skip the two logical fields in columns 41-56.
                read(iu, '(A)', iostat=ios) line2
                if (ios /= 0) exit
                call parse_line_f64s(line2, 10, nd_fields, nt)
                if (nt < 7) cycle
                nd_count = nint(nd_fields(1))
                nd_limit = nint(nd_fields(2))
                if (nd_count < 1 .or. nd_count > 3 .or. nd_limit < 0) cycle
                dam%initial_sec = 3600 * int(nd_fields(3) / 100) + 60 * mod(nint(nd_fields(3)), 100)
                dam%interval_sec = nd_fields(4) * 3600.0d0
                dam%rapid_sec = nd_fields(5) * 3600.0d0
                dam%min_open = max(0.0d0, nd_fields(6))
                dam%max_open = nd_fields(7)
                read(iu, *, iostat=ios) dam%monitor_node
                if (ios /= 0) exit
                call read_fixed8_reals(iu, 2, nd_fields(1:2))
                dam%open_rate = nd_fields(1)
                dam%close_rate = nd_fields(2)
                if (nd_limit > 0) then
                  allocate(dam%limits(3, nd_limit))
                  allocate(rvals(3 * nd_limit))
                  call read_fixed8_reals(iu, 3 * nd_limit, rvals)
                  dam%limits = reshape(rvals, shape(dam%limits))
                  deallocate(rvals)
                end if
                do nd_cp = 1, nd_count
                  read(iu, *, iostat=ios) ival
                  if (ios /= 0) exit
                  call read_fixed8_reals(iu, 9, nd_targets(1:9))
                  call read_fixed8_reals(iu, 6, nd_targets(10:15))
                  if (nd_cp == 1) dam%target_z = nd_targets(5)
                  if (nd_cp == 1 .and. ival /= nd_node - 1) then
                    dam%hinge_node = ival
                    dam%has_hp_cp = .true.
                    dam%hp_z = nd_targets
                  else if (nd_cp < 3) then
                    dam%has_min_cp = .true.
                    dam%min_z = nd_targets
                  else
                    dam%has_max_cp = .true.
                    dam%max_z = nd_targets
                  end if
                end do
              end associate
            end if
          else if (index(uline, 'Time Series of Gate Opening Data for:') == 1) then
            call split_fixed_rrr(uline(38:), nd_riv, nd_rch, nd_rs)
            read(iu, '(A)', iostat=ios) line2  ! node_id n_gates T F F
            do
              read(iu, '(A)', iostat=ios) line2
              if (ios /= 0) exit
              if (index(adjustl(line2), 'Gate:') == 1) then
                gt_name = adjustl(trim(line2(index(line2, 'Gate:')+5:)))
                read(iu, '(A)', iostat=ios) line3
                call parse_i32_str(line3, np, ok)
                if (ios == 0 .and. ok .and. np > 0 .and. nbc < MAX_BC) then
                  nbc = nbc + 1
                  bcs(nbc)%kind = BC_GATE_TS
                  bcs(nbc)%river = trim(nd_riv)
                  bcs(nbc)%reach = trim(nd_rch)
                  bcs(nbc)%rs    = trim(nd_rs)
                  bcs(nbc)%bcline = trim(gt_name)
                  bcs(nbc)%n_pts = np
                  allocate(bcs(nbc)%t_sec(np), bcs(nbc)%vals(np))
                  call read_fixed8_pairs(iu, np, 3600.0d0, bcs(nbc)%t_sec, bcs(nbc)%vals)
                end if
              else
                backspace(iu)
                exit
              end if
            end do

          else if (trim(uline) == 'Breach Data') then
            read(iu, '(A)', iostat=ios) line2
            if (ios /= 0) exit
            call parse_i32_str(line2(1:8), n, ok)
            if (ok .and. n > 0) params%active_breach = .true.
          else if (index(uline, 'Hydrograph Data') == 1) then
            read(iu, '(A)', iostat=ios) line
            call parse_i32_str(line, n_q_hdr, ok)
            ! Scan subsequent lines until next major section
            do
              read(iu, '(A)', iostat=ios) line
              if (ios /= 0) exit
              uline = adjustl(line)
              if (index(uline, 'Internal Observed') == 1 .or. &
                  index(uline, 'Ground Water Interflows') == 1 .or. &
                  index(uline, 'Old River Diversions') == 1 .or. &
                  index(uline, 'HYDROGRAPH LOCATIONS') == 1) then
                backspace(iu)
                exit
              end if
              if (index(uline, 'Upstream Flow Hydrograph') == 1 .or. &
                  index(uline, 'Flow Hydrograph') == 1) then
                read(iu, '(A)', iostat=ios) line
                call parse_i32_str(line, np, ok)
                if (ios == 0 .and. ok .and. np > 0 .and. nbc < MAX_BC) then
                  nbc = nbc + 1
                  bcs(nbc)%kind = BC_FLOW_US
                  bcs(nbc)%n_pts = np
                  bcs(nbc)%dt_bc_sec = dt_hyd
                  allocate(bcs(nbc)%t_sec(np), bcs(nbc)%vals(np))
                  call read_fixed8_pairs(iu, np, 3600.0d0, bcs(nbc)%t_sec, bcs(nbc)%vals)
                end if
              else if (index(uline, 'Downstream Stage Hydrograph') == 1 .or. &
                       index(uline, 'Stage Hydrograph') == 1) then
                read(iu, '(A)', iostat=ios) line
                call parse_i32_str(line, np, ok)
                if (ios == 0 .and. ok .and. np > 0 .and. nbc < MAX_BC) then
                  nbc = nbc + 1
                  bcs(nbc)%kind = BC_STAGE
                  bcs(nbc)%n_pts = np
                  bcs(nbc)%dt_bc_sec = dt_hyd
                  allocate(bcs(nbc)%t_sec(np), bcs(nbc)%vals(np))
                  call read_fixed8_pairs(iu, np, 3600.0d0, bcs(nbc)%t_sec, bcs(nbc)%vals)
                end if
              else if (index(uline, 'Downstream Normal Depth') == 1 .or. &
                       index(uline, 'Normal Depth') == 1) then
                read(iu, '(A)', iostat=ios) line
                call parse_f64_str(line, rval, ok)
                if (ios == 0 .and. ok .and. nbc < MAX_BC) then
                  nbc = nbc + 1
                  bcs(nbc)%kind = BC_NORMAL_D
                  bcs(nbc)%slope = rval
                end if
              else if (index(uline, 'Downstream Rating Curve') == 1 .or. &
                       index(uline, 'Rating Curve') == 1) then
                read(iu, '(A)', iostat=ios) line
                call parse_i32_str(line, np, ok)
                if (ios == 0 .and. ok .and. np > 0 .and. nbc < MAX_BC) then
                  nbc = nbc + 1
                  bcs(nbc)%kind = BC_RATING
                  bcs(nbc)%n_pts = np
                  allocate(bcs(nbc)%t_sec(np), bcs(nbc)%vals(np))
                  call read_fixed8_rc_pairs(iu, np, bcs(nbc)%t_sec, bcs(nbc)%vals)
                end if
              end if
            end do

          else if (index(uline, 'Ground Water Interflows') == 1) then
            read(iu, '(A)', iostat=ios) line
            call parse_i32_str(line, n_gw_hdr, ok)
            if (ios == 0 .and. ok .and. n_gw_hdr > 0) then
              ! Each GW entry has 4-col header (id1 id2 type coeff) + optional Stage Time Series
              do k = 1, n_gw_hdr
                read(iu, '(A)', iostat=ios) line
                if (ios /= 0) exit
                if (index(adjustl(line), 'Old River') == 1) then
                  backspace(iu); exit
                end if
                call parse_line_f64s(line, 4, tok4, nt)
                if (nt >= 4 .and. ngw < MAX_GW) then
                  ngw = ngw + 1
                  gws(ngw)%sa_idx = nint(tok4(1))
                  gws(ngw)%xs_us  = nint(tok4(2))
                  gws(ngw)%kind   = nint(tok4(3))
                  gws(ngw)%coeff  = tok4(4)
                  gws(ngw)%gw_elev = 0.0d0
                  read(iu, '(A)', iostat=ios) line2
                  if (ios == 0) then
                    if (index(adjustl(line2), 'Ground Water Stage Time Series') == 1) then
                      read(iu, '(A)', iostat=ios) line3
                      call parse_i32_str(line3, np, ok)
                      if (ios == 0 .and. ok .and. np > 0) then
                        gws(ngw)%n_pts = np
                        allocate(gws(ngw)%t_sec(np), gws(ngw)%elevs(np))
                        call read_fixed8_pairs(iu, np, 3600.0d0, gws(ngw)%t_sec, gws(ngw)%elevs)
                        gws(ngw)%gw_elev = gws(ngw)%elevs(1)
                      end if
                    else
                      backspace(iu)
                    end if
                  end if
                end if
              end do
            end if

          else if (index(uline, 'Lateral Inflows, Ungaged') == 1) then
            read(iu, '(A)', iostat=ios) line
            lat_node = 0
            do
              read(iu, '(A)', iostat=ios) line
              if (ios /= 0) exit
              uline = adjustl(line)
              if (index(uline, 'Stage and Flow Boundary') == 1 .or. &
                  index(uline, 'Time Slicing') == 1 .or. &
                  index(uline, 'HYDROGRAPH LOCATIONS') == 1) then
                backspace(iu); exit
              end if
              if (index(uline, 'Lateral Inflow Hydrograph') == 1 .or. &
                  index(uline, 'Lateral Inflow Time Series') == 1) then
                read(iu, '(A)', iostat=ios) line2
                call parse_i32_str(line2, np, ok)
                if (ios == 0 .and. ok .and. np > 0 .and. nbc < MAX_BC) then
                  nbc = nbc + 1
                  bcs(nbc)%kind = BC_LAT_INFLOW
                  bcs(nbc)%xs_idx = lat_node
                  bcs(nbc)%n_pts = np
                  bcs(nbc)%dt_bc_sec = dt_hyd
                  allocate(bcs(nbc)%t_sec(np), bcs(nbc)%vals(np))
                  call read_fixed8_pairs(iu, np, 3600.0d0, bcs(nbc)%t_sec, bcs(nbc)%vals)
                end if
                lat_node = 0
              else
                call parse_line_f64s(uline, 4, tok4, nt)
                if (nt >= 1 .and. abs(tok4(1)) < huge(lat_node)) lat_node = nint(tok4(1))
              end if
            end do

          else if (index(uline, 'HYDROGRAPH LOCATIONS') == 1) then
            read(iu, '(A)', iostat=ios) line
            call parse_i32_str(line, n, ok)
            if (ios == 0 .and. ok .and. n > 0) then
              n = min(n, MAX_HYD_LOCS)
              params%n_hyd_locs = n
              call read_fixed8_ints(iu, n, params%hyd_locs(1:n))
            end if
          end if
        end do
        close(iu)
      end if
    end if

    params%total_sec = max(1.0d0, (params%end_jdn - params%start_jdn) * 86400.0d0)

    ! 4. Parse .uNN file (critical for 2D Flow Area BCs, Initial Flows by River/Reach/RS, Initial SA Elev, Normal Depth slopes)
    if (len_trim(flow_ext) == 0) flow_ext = 'u'//trim(x_arg(max(1,len_trim(x_arg)-1):))
    u_path = trim(proj_dir)//trim(proj_prefix)//'.'//trim(adjustl(flow_ext))
    inquire(file=trim(u_path), exist=ex)
    if (ex) then
      open(newunit=iu, file=trim(u_path), status='old', action='read', iostat=ios)
      if (ios == 0) then
        call parse_u_file(iu, params, bcs, nbc)
        close(iu)
      end if
    end if

    ! 5. Parse .gNN file for structure Outlet Rating Curves, 1D Pump Stations, & Modified Puls RCs
    if (len_trim(geom_ext) > 0) then
      g_path = trim(proj_dir)//trim(proj_prefix)//'.'//trim(adjustl(geom_ext))
      params%geom_path = trim(g_path)
      inquire(file=trim(g_path), exist=ex)
      if (ex) then
        open(newunit=iu, file=trim(g_path), status='old', action='read', iostat=ios)
        if (ios == 0) then
          call parse_g_file(iu, bcs, nbc, params)
          close(iu)
        end if
      end if
    end if

  end subroutine load_unsteady_inputs

  subroutine parse_u_file(iu, params, bcs, nbc)
    integer, intent(in) :: iu
    type(sim_params_t), intent(inout) :: params
    type(hydro_bc_t), intent(inout) :: bcs(MAX_BC)
    integer, intent(inout) :: nbc

    character(len=512) :: line, rhs
    character(len=64)  :: fields(20), kval
    character(len=32)  :: cur_riv, cur_rch, cur_rs, cur_2d, cur_pump
    character(len=64)  :: cur_bcline, cur_gate, cur_connection
    real(real64) :: cur_dt, cur_gate_dt, rval, fixed_start_jdn, gate_fixed_jdn, t_off_sec
    real(real64) :: targets(15), r1, r2, r3, r4, r5
    real(real64), allocatable :: skip_buf(:)
    integer :: ios, nf, np, cur_bc_idx, cur_gate_idx, cur_nd_idx, cur_rs_idx, cur_op_idx, i, j, ival, op_t
    logical :: ok, ok2, fnd, use_fixed_start, bc_shifted, gate_fixed, gate_shifted, dup_gate

    cur_riv = ' '; cur_rch = ' '; cur_rs = ' '; cur_2d = ' '; cur_pump = ' '; cur_bcline = ' '; cur_gate = ' '; cur_connection = ' '
    cur_dt = 3600.0d0; cur_gate_dt = 3600.0d0
    cur_bc_idx = 0; cur_gate_idx = 0; cur_nd_idx = 0; cur_rs_idx = 0; cur_op_idx = 0
    use_fixed_start = .false.; bc_shifted = .false.
    gate_fixed = .false.; gate_shifted = .false.
    fixed_start_jdn = params%start_jdn; gate_fixed_jdn = params%start_jdn

    do
      read(iu, '(A)', iostat=ios) line
      if (ios /= 0) exit

      if (index(line, 'Initial Storage Elev=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_comma_fields(rhs, 12, fields, nf)
        if (nf >= 2 .and. params%n_init_sa < MAX_INIT_SA) then
          params%n_init_sa = params%n_init_sa + 1
          params%init_sa_name(params%n_init_sa) = trim(fields(1))
          call parse_f64_str(fields(2), rval, ok)
          if (ok) params%init_sa_z(params%n_init_sa) = rval
        end if

      else if (index(line, 'Initial RRR Elev=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_comma_fields(rhs, 12, fields, nf)
        if (nf >= 4 .and. params%n_init_rrr < MAX_INIT_RRR) then
          call parse_f64_str(fields(4), rval, ok)
          if (ok) then
            params%n_init_rrr = params%n_init_rrr + 1
            params%init_rrr_riv(params%n_init_rrr) = trim(fields(1))
            params%init_rrr_rch(params%n_init_rrr) = trim(fields(2))
            params%init_rrr_rs(params%n_init_rrr)  = trim(fields(3))
            params%init_rrr_z(params%n_init_rrr)   = rval
          end if
        end if

      else if (index(line, 'Boundary Location=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_comma_fields(rhs, 12, fields, nf)
        ! Format: River, Reach, RS, ?, Connection, SA-2D, PumpSta, BC Line Name
        cur_riv = fields(1); cur_rch = fields(2); cur_rs = fields(3)
        cur_2d = ' '; cur_pump = ' '; cur_bcline = ' '
        cur_connection = ' '
        if (nf >= 5) cur_connection = fields(5)
        if (nf >= 6) cur_2d = fields(6)
        if (nf >= 7) cur_pump = fields(7)
        if (nf >= 8) cur_bcline = fields(8)
        cur_bc_idx = 0; cur_gate_idx = 0; cur_nd_idx = 0; cur_rs_idx = 0; cur_op_idx = 0
        cur_gate = ' '
        use_fixed_start = .false.
        bc_shifted = .false.
        fixed_start_jdn = params%start_jdn

      else if (index(line, 'Navigation Dam=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_comma_fields(rhs, 20, fields, nf)
        if (.not. allocated(params%nav_dams)) allocate(params%nav_dams(MAX_NAVDAM))
        cur_nd_idx = 0
        do i = 1, params%n_nav_dams
          if (str_ieq(params%nav_dams(i)%river, cur_riv) .and. &
              str_ieq(params%nav_dams(i)%reach, cur_rch) .and. &
              str_ieq(params%nav_dams(i)%rs, cur_rs)) then
            cur_nd_idx = i
            exit
          end if
        end do
        if (cur_nd_idx == 0 .and. params%n_nav_dams < MAX_NAVDAM) then
          params%n_nav_dams = params%n_nav_dams + 1
          cur_nd_idx = params%n_nav_dams
          params%nav_dams(cur_nd_idx)%river = trim(cur_riv)
          params%nav_dams(cur_nd_idx)%reach = trim(cur_rch)
          params%nav_dams(cur_nd_idx)%rs    = trim(cur_rs)
        end if
        if (cur_nd_idx > 0) then
          if (nf >= 4) then
            associate (dam => params%nav_dams(cur_nd_idx))
              call parse_f64_str(fields(1), rval, ok)
              if (ok) dam%interval_sec = 3600.0d0 * rval
              call parse_f64_str(fields(2), rval, ok)
              if (ok) dam%rapid_sec = 3600.0d0 * rval
              call parse_i32_str(fields(3), ival, ok)
              if (ok) dam%initial_sec = 3600 * (ival / 100) + 60 * mod(ival, 100)
              call parse_f64_str(fields(4), rval, ok)
              if (ok) dam%min_open = max(0.0d0, rval)
            end associate
          end if
          if (nf >= 5) then
            call parse_f64_str(fields(5), rval, ok)
            if (ok .and. rval > 0.0d0) params%nav_dams(cur_nd_idx)%open_rate = rval
          end if
          if (nf >= 6) then
            call parse_f64_str(fields(6), rval, ok)
            if (ok .and. rval > 0.0d0) params%nav_dams(cur_nd_idx)%close_rate = rval
          end if
          if (nf >= 8) then
            call parse_f64_str(fields(8), rval, ok)
            if (ok .and. rval > 0.0d0) params%nav_dams(cur_nd_idx)%max_open = rval
          end if
        end if

      else if (index(line, 'Navigation Dam SFT=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_i32_str(rhs, np, ok)
        if (ok .and. np > 0) then
          allocate(skip_buf(np))
          if (cur_nd_idx > 0) then
            if (allocated(params%nav_dams(cur_nd_idx)%limits)) deallocate(params%nav_dams(cur_nd_idx)%limits)
            allocate(params%nav_dams(cur_nd_idx)%limits(3, np))
          end if
          do j = 1, 3
            call read_fixed8_reals(iu, np, skip_buf)
            if (cur_nd_idx > 0) params%nav_dams(cur_nd_idx)%limits(j,:) = skip_buf
          end do
          deallocate(skip_buf)
        end if

      else if (index(line, 'Navigation Dam Hinge Point RRR=') == 1) then
        if (cur_nd_idx > 0) then
          call parse_eq_val(line, rhs)
          call parse_comma_fields(rhs, 12, fields, nf)
          if (nf >= 3) then
            params%nav_dams(cur_nd_idx)%hinge_river = trim(fields(1))
            params%nav_dams(cur_nd_idx)%hinge_reach = trim(fields(2))
            params%nav_dams(cur_nd_idx)%hinge_rs    = trim(fields(3))
          end if
        end if

      else if (index(line, 'Navigation Dam CP ') == 1 .and. cur_nd_idx > 0) then
        call parse_eq_val(line, rhs)
        call parse_comma_fields(rhs, 20, fields, nf)
        if (nf < 9 .or. len_trim(fields(1)) == 0) cycle
        targets = 0.0d0
        ok2 = .true.
        do j = 1, min(nf, 15)
          call parse_f64_str(fields(j), targets(j), ok)
          if (.not. ok) ok2 = .false.
        end do
        if (.not. ok2) cycle
        associate (dam => params%nav_dams(cur_nd_idx))
          if (index(line, 'Navigation Dam CP Hinge Point=') == 1) then
            dam%has_hp_cp = .true.
            dam%hp_z = targets
            dam%target_z = targets(5)
          else if (index(line, 'Navigation Dam CP Min Pool=') == 1) then
            dam%has_min_cp = .true.
            dam%min_z = targets
            if (.not. dam%has_hp_cp) dam%target_z = targets(5)
          else if (index(line, 'Navigation Dam CP Max Pool=') == 1) then
            dam%has_max_cp = .true.
            dam%max_z = targets
            if (.not. (dam%has_hp_cp .or. dam%has_min_cp)) dam%target_z = targets(5)
          end if
        end associate

      else if (index(line, 'Rule Operation=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_kv_field(rhs, 'Type', kval, fnd)
        op_t = 0
        if (fnd) call parse_i32_str(kval, op_t, ok)
        cur_op_idx = 0
        if (op_t == 2 .or. op_t == 3 .or. op_t == 4 .or. op_t == 5) then
          if (.not. allocated(params%rule_sets)) allocate(params%rule_sets(MAX_RULE_SETS))
          if (cur_rs_idx == 0 .and. params%n_rule_sets < MAX_RULE_SETS) then
            params%n_rule_sets = params%n_rule_sets + 1
            cur_rs_idx = params%n_rule_sets
            if (len_trim(cur_pump) > 0) then
              params%rule_sets(cur_rs_idx)%target_kind = 2
              params%rule_sets(cur_rs_idx)%pump_sta = trim(cur_pump)
            else
              params%rule_sets(cur_rs_idx)%target_kind = 1
              params%rule_sets(cur_rs_idx)%river = trim(cur_riv)
              params%rule_sets(cur_rs_idx)%reach = trim(cur_rch)
              params%rule_sets(cur_rs_idx)%rs    = trim(cur_rs)
            end if
          end if
          if (cur_rs_idx > 0) then
            if (params%rule_sets(cur_rs_idx)%n_ops < MAX_RULE_OPS) then
              params%rule_sets(cur_rs_idx)%n_ops = params%rule_sets(cur_rs_idx)%n_ops + 1
              cur_op_idx = params%rule_sets(cur_rs_idx)%n_ops
              params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%op_type = op_t
              call parse_kv_field(rhs, 'Var Name', kval, fnd)
              if (fnd) params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%var_name = trim(kval)
              call parse_kv_field(rhs, 'Gate', kval, fnd)
              if (fnd) params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%gate_name = trim(kval)
              call parse_kv_field(rhs, 'PumpGroup', kval, fnd)
              if (fnd) params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%pump_group = trim(kval)
              call parse_kv_field(rhs, 'PumpName', kval, fnd)
              if (fnd) params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%pump_name = trim(kval)
              call parse_kv_field(rhs, 'Sim Group', kval, fnd)
              if (fnd) params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%sim_group = trim(kval)
              call parse_kv_field(rhs, 'Sim Function', kval, fnd)
              if (fnd) params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%sim_func = trim(kval)
              call parse_kv_field(rhs, 'River', kval, fnd)
              if (fnd) params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%ref_river = trim(kval)
              call parse_kv_field(rhs, 'Reach', kval, fnd)
              if (fnd) params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%ref_reach = trim(kval)
              call parse_kv_field(rhs, 'RS', kval, fnd)
              if (fnd) params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%ref_rs = trim(kval)
              call parse_kv_field(rhs, 'Time', kval, fnd)
              if (fnd) then
                call parse_i32_str(kval, ival, ok)
                if (ok) params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%time_mode = ival
              end if
              call parse_kv_field(rhs, 'Branch Type', kval, fnd)
              if (fnd) then
                call parse_i32_str(kval, ival, ok)
                if (ok) params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%branch_type = ival
              end if
              call parse_kv_field(rhs, 'Branch Or', kval, fnd)
              if (fnd) then
                call parse_i32_str(kval, ival, ok)
                if (ok) params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%branch_or = ival
              end if
              call parse_kv_field(rhs, 'BranchCompare1', kval, fnd)
              if (fnd) then
                call parse_i32_str(kval, ival, ok)
                if (ok) params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%cmp1 = ival
              end if
              call parse_kv_field(rhs, 'BranchCompare2', kval, fnd)
              if (fnd) then
                call parse_i32_str(kval, ival, ok)
                if (ok) params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%cmp2 = ival
              end if
            end if
          end if
        end if

      else if (index(line, 'Rule Expression=') == 1) then
        if (cur_rs_idx > 0 .and. cur_op_idx > 0) then
          call parse_eq_val(line, rhs)
          j = params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%n_expr
          if (len_trim(rhs) > 0 .and. j < 4) then
            j = j + 1
            params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%n_expr = j
            params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%expr_coef(j)  = 1.0d0
            params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%expr_var(j)   = ' '
            params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%expr_const(j) = 0.0d0
            call parse_kv_field(rhs, 'Coefficient', kval, fnd)
            if (fnd) then
              call parse_f64_str(kval, rval, ok)
              if (ok) params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%expr_coef(j) = rval
            end if
            call parse_kv_field(rhs, 'Variable', kval, fnd)
            if (fnd) params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%expr_var(j) = trim(kval)
            call parse_kv_field(rhs, 'Constant', kval, fnd)
            if (fnd) then
              call parse_f64_str(kval, rval, ok)
              if (ok) params%rule_sets(cur_rs_idx)%ops(cur_op_idx)%expr_const(j) = rval
            end if
          end if
        end if

      else if (index(line, 'Rule Gate Data=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_comma_fields(rhs, 12, fields, nf)
        if (.not. allocated(params%rule_gates)) allocate(params%rule_gates(MAX_RULE_GATES))
        if (nf >= 6 .and. params%n_rule_gates < MAX_RULE_GATES) then
          params%n_rule_gates = params%n_rule_gates + 1
          j = params%n_rule_gates
          params%rule_gates(j)%river = trim(cur_riv)
          params%rule_gates(j)%reach = trim(cur_rch)
          params%rule_gates(j)%rs    = trim(cur_rs)
          params%rule_gates(j)%gate_name = trim(fields(1))
          call parse_f64_str(fields(2), r1, ok); if (ok) params%rule_gates(j)%open_rate  = max(0.0d0, r1)
          call parse_f64_str(fields(3), r2, ok); if (ok) params%rule_gates(j)%close_rate = max(0.0d0, r2)
          call parse_f64_str(fields(4), r3, ok); if (ok) params%rule_gates(j)%max_open   = max(0.0d0, r3)
          call parse_f64_str(fields(5), r4, ok); if (ok) params%rule_gates(j)%min_open   = max(0.0d0, r4)
          call parse_f64_str(fields(6), r5, ok); if (ok) then
            params%rule_gates(j)%init_open   = r5
            params%rule_gates(j)%cur_open    = r5
            params%rule_gates(j)%target_open = r5
          end if
        end if

      else if (index(line, 'Gate Name=') == 1) then
        call parse_eq_val(line, rhs)
        cur_gate = trim(adjustl(rhs))
        cur_gate_dt = 3600.0d0
        cur_gate_idx = 0
        gate_fixed = .false.
        gate_shifted = .false.
        gate_fixed_jdn = params%start_jdn

      else if (index(line, 'Gate Time Interval=') == 1) then
        call parse_eq_val(line, rhs)
        cur_gate_dt = parse_interval_sec(rhs)

      else if (index(line, 'Gate Use Fixed Start Time=') == 1) then
        call parse_eq_val(line, rhs)
        call str_upper(rhs)
        gate_fixed = (index(rhs, 'TRUE') > 0 .or. trim(adjustl(rhs)) == '1')
        if (.not. gate_fixed) gate_shifted = .false.

      else if (index(line, 'Gate Fixed Start Date/Time=') == 1) then
        call parse_eq_val(line, rhs)
        if (gate_fixed .and. len_trim(adjustl(rhs)) >= 9) then
          gate_fixed_jdn = parse_ras_datetime(rhs)
          if (cur_gate_idx > 0 .and. (.not. gate_shifted)) then
            t_off_sec = (gate_fixed_jdn - params%start_jdn) * 86400.0d0
            do i = 1, bcs(cur_gate_idx)%n_pts
              bcs(cur_gate_idx)%t_sec(i) = bcs(cur_gate_idx)%t_sec(i) + t_off_sec
            end do
            gate_shifted = .true.
          end if
        end if

      else if (index(line, 'Gate Openings=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_i32_str(rhs, np, ok)
        if (ok .and. np > 0 .and. nbc < MAX_BC) then
          if (len_trim(cur_riv) == 0) cur_riv = cur_connection
          dup_gate = .false.
          do i = 1, nbc
            if (bcs(i)%kind == BC_GATE_TS .and. str_ieq(bcs(i)%bcline, cur_gate) .and. &
                str_ieq(bcs(i)%river, cur_riv) .and. str_ieq(bcs(i)%reach, cur_rch) .and. &
                str_ieq(bcs(i)%rs, cur_rs)) then
              dup_gate = .true.
              exit
            end if
          end do
          if (dup_gate) then
            allocate(skip_buf(np))
            call read_fixed8_reals(iu, np, skip_buf)
            deallocate(skip_buf)
          else
            nbc = nbc + 1
            cur_gate_idx = nbc
            bcs(nbc)%kind = BC_GATE_TS
            bcs(nbc)%river = trim(cur_riv)
            bcs(nbc)%reach = trim(cur_rch)
            bcs(nbc)%rs    = trim(cur_rs)
            bcs(nbc)%bcline = trim(cur_gate)
            bcs(nbc)%dt_bc_sec = cur_gate_dt
            bcs(nbc)%n_pts = np
            allocate(bcs(nbc)%t_sec(np), bcs(nbc)%vals(np))
            call read_fixed8_reals(iu, np, bcs(nbc)%vals)
            t_off_sec = merge((gate_fixed_jdn - params%start_jdn) * 86400.0d0, 0.0d0, gate_fixed)
            do i = 1, np
              bcs(nbc)%t_sec(i) = dble(i - 1) * cur_gate_dt + t_off_sec
            end do
            gate_shifted = gate_fixed
          end if
        end if

      else if (index(line, 'Interval=') == 1) then
        call parse_eq_val(line, rhs)
        cur_dt = parse_interval_sec(rhs)

      else if (index(line, 'Use Fixed Start Time=') == 1) then
        call parse_eq_val(line, rhs)
        call str_upper(rhs)
        use_fixed_start = (index(rhs, 'TRUE') > 0 .or. trim(adjustl(rhs)) == '1')
        if (.not. use_fixed_start) bc_shifted = .false.

      else if (index(line, 'Fixed Start Date/Time=') == 1) then
        call parse_eq_val(line, rhs)
        if (use_fixed_start .and. len_trim(adjustl(rhs)) >= 9) then
          fixed_start_jdn = parse_ras_datetime(rhs)
          if (cur_bc_idx > 0 .and. (.not. bc_shifted)) then
            t_off_sec = (fixed_start_jdn - params%start_jdn) * 86400.0d0
            do i = 1, bcs(cur_bc_idx)%n_pts
              bcs(cur_bc_idx)%t_sec(i) = bcs(cur_bc_idx)%t_sec(i) + t_off_sec
            end do
            bc_shifted = .true.
          end if
        end if

      else if (index(line, 'Flow Hydrograph=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_i32_str(rhs, np, ok)
        if (ok .and. np > 0 .and. len_trim(cur_2d) > 0 .and. nbc < MAX_BC) then
          nbc = nbc + 1
          cur_bc_idx = nbc
          bcs(nbc)%kind = BC_2D_FLOW
          bcs(nbc)%area2d = trim(cur_2d)
          bcs(nbc)%bcline = trim(cur_bcline)
          bcs(nbc)%dt_bc_sec = cur_dt
          bcs(nbc)%n_pts = np
          allocate(bcs(nbc)%t_sec(np), bcs(nbc)%vals(np))
          call read_fixed8_reals(iu, np, bcs(nbc)%vals)
          t_off_sec = merge((fixed_start_jdn - params%start_jdn) * 86400.0d0, 0.0d0, use_fixed_start)
          do i = 1, np
            bcs(nbc)%t_sec(i) = dble(i - 1) * cur_dt + t_off_sec
          end do
          bc_shifted = use_fixed_start
        else if (ok .and. np > 0 .and. len_trim(cur_riv) > 0 .and. len_trim(cur_rs) > 0 .and. nbc < MAX_BC) then
          nbc = nbc + 1
          cur_bc_idx = nbc
          bcs(nbc)%kind = BC_OUTLET_TS
          bcs(nbc)%river = trim(cur_riv)
          bcs(nbc)%reach = trim(cur_rch)
          bcs(nbc)%rs    = trim(cur_rs)
          bcs(nbc)%dt_bc_sec = cur_dt
          bcs(nbc)%n_pts = np
          allocate(bcs(nbc)%t_sec(np), bcs(nbc)%vals(np))
          call read_fixed8_reals(iu, np, bcs(nbc)%vals)
          t_off_sec = merge((fixed_start_jdn - params%start_jdn) * 86400.0d0, 0.0d0, use_fixed_start)
          do i = 1, np
            bcs(nbc)%t_sec(i) = dble(i - 1) * cur_dt + t_off_sec
          end do
          bc_shifted = use_fixed_start
        end if

      else if (index(line, 'Stage Hydrograph=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_i32_str(rhs, np, ok)
        if (ok .and. np > 0 .and. len_trim(cur_2d) > 0 .and. nbc < MAX_BC) then
          nbc = nbc + 1
          cur_bc_idx = nbc
          bcs(nbc)%kind = BC_2D_STAGE
          bcs(nbc)%area2d = trim(cur_2d)
          bcs(nbc)%bcline = trim(cur_bcline)
          bcs(nbc)%dt_bc_sec = cur_dt
          bcs(nbc)%n_pts = np
          allocate(bcs(nbc)%t_sec(np), bcs(nbc)%vals(np))
          call read_fixed8_reals(iu, np, bcs(nbc)%vals)
          t_off_sec = merge((fixed_start_jdn - params%start_jdn) * 86400.0d0, 0.0d0, use_fixed_start)
          do i = 1, np
            bcs(nbc)%t_sec(i) = dble(i - 1) * cur_dt + t_off_sec
          end do
          bc_shifted = use_fixed_start
        end if

      else if (index(line, 'Precipitation Hydrograph=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_i32_str(rhs, np, ok)
        if (ok .and. np > 0 .and. nbc < MAX_BC) then
          nbc = nbc + 1
          cur_bc_idx = nbc
          bcs(nbc)%kind = BC_PRECIP
          bcs(nbc)%area2d = trim(cur_2d)
          bcs(nbc)%bcline = trim(cur_bcline)
          bcs(nbc)%dt_bc_sec = cur_dt
          bcs(nbc)%n_pts = np
          allocate(bcs(nbc)%t_sec(np), bcs(nbc)%vals(np))
          call read_fixed8_reals(iu, np, bcs(nbc)%vals)
          t_off_sec = merge((fixed_start_jdn - params%start_jdn) * 86400.0d0, 0.0d0, use_fixed_start)
          do i = 1, np
            bcs(nbc)%t_sec(i) = dble(i - 1) * cur_dt + t_off_sec
          end do
          bc_shifted = use_fixed_start
        end if

      else if (index(line, 'Normal Depth=') == 1 .or. index(line, 'Friction Slope=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_comma_fields(rhs, 12, fields, nf)
        call parse_f64_str(fields(1), rval, ok)
        if (ok) then
          if (len_trim(cur_2d) > 0 .and. nbc < MAX_BC) then
            nbc = nbc + 1
            cur_bc_idx = nbc
            bcs(nbc)%kind = BC_2D_NORMAL
            bcs(nbc)%area2d = trim(cur_2d)
            bcs(nbc)%bcline = trim(cur_bcline)
            bcs(nbc)%slope = rval
          else if (cur_bc_idx == 0 .and. len_trim(cur_riv) > 0) then
            ! Store friction slope on any 1D Normal Depth BC lacking one
            do i = 1, nbc
              if (bcs(i)%kind == BC_NORMAL_D .and. len_trim(bcs(i)%river) == 0) then
                bcs(i)%river = trim(cur_riv)
                bcs(i)%reach = trim(cur_rch)
                bcs(i)%rs    = trim(cur_rs)
                if (bcs(i)%slope <= 0.0d0) bcs(i)%slope = rval
                exit
              end if
            end do
          end if
        end if

      else if (index(line, 'Flow Hydrograph QMult=') == 1) then
        ! Only the raw series loaded above need scaling. Upstream and
        ! lateral series in the .b workfile already contain adjusted flows.
        if (cur_bc_idx > 0) then
          select case (bcs(cur_bc_idx)%kind)
          case (BC_2D_FLOW, BC_OUTLET_TS)
            call parse_eq_val(line, rhs)
            call parse_f64_str(rhs, rval, ok)
            if (ok) bcs(cur_bc_idx)%vals = bcs(cur_bc_idx)%vals * rval
          end select
        end if

      else if (index(line, 'Flow Hydrograph Slope=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_comma_fields(rhs, 12, fields, nf)
        call parse_f64_str(fields(1), rval, ok)
        if (ok .and. cur_bc_idx > 0) bcs(cur_bc_idx)%slope = rval

      else if (index(line, 'Stage Hydrograph Use Initial Stage=') == 1) then
        call parse_eq_val(line, rhs)
        call str_upper(rhs)
        if (cur_bc_idx > 0) then
          bcs(cur_bc_idx)%use_init_stage = (index(rhs, '-1') > 0 .or. index(rhs, 'TRUE') > 0 .or. trim(adjustl(rhs)) == '1')
        end if

      else if (index(line, 'Stage Hydrograph TW Check=') == 1) then
        call parse_eq_val(line, rhs)
        call str_upper(rhs)
        if (cur_bc_idx > 0) then
          bcs(cur_bc_idx)%tw_check = (index(rhs, '-1') > 0 .or. index(rhs, 'TRUE') > 0 .or. trim(adjustl(rhs)) == '1')
        end if

      else if (index(line, 'Non-Newtonian Method=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_i32_str(rhs, ival, ok); if (ok) params%non_newt_method = ival
      else if (index(line, 'Non-Newtonian Constant Vol Conc=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_f64_str(rhs, rval, ok); if (ok) params%cv_conc = rval
      else if (index(line, 'User Yeild=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_f64_str(rhs, rval, ok); if (ok) params%yield_stress = rval
      else if (index(line, 'User Viscosity=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_f64_str(rhs, rval, ok); if (ok) params%viscosity_k = rval
      else if (index(line, 'Lava Activation=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_i32_str(rhs, ival, ok); if (ok) params%lava_active = ival
      end if
    end do
  end subroutine parse_u_file

  subroutine parse_g_file(iu, bcs, nbc, params)
    integer, intent(in) :: iu
    type(hydro_bc_t), intent(inout) :: bcs(MAX_BC)
    integer, intent(inout) :: nbc
    type(sim_params_t), intent(inout), optional :: params

    character(len=512) :: line, rhs
    character(len=64)  :: fields(12)
    character(len=32)  :: cur_riv, cur_rch, cur_rs, mp_riv, mp_rch
    real(real64) :: r1, r2
    real(real64), allocatable :: flat(:)
    integer :: ios, nf, np, ps_idx, mp_idx, p_idx, k, ival
    logical :: ok, ok2

    cur_riv = ' '; cur_rch = ' '; cur_rs = ' '
    mp_riv = ' '; mp_rch = ' '
    ps_idx = 0
    do
      read(iu, '(A)', iostat=ios) line
      if (ios /= 0) exit
      if (index(line, 'River Reach=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_comma_fields(rhs, 12, fields, nf)
        cur_riv = ' '; cur_rch = ' '; cur_rs = ' '; ps_idx = 0
        if (nf >= 1) cur_riv = trim(fields(1))
        if (nf >= 2) cur_rch = trim(fields(2))
      else if (index(line, 'Type RM Length L Ch R =') == 1) then
        call parse_eq_val(line, rhs)
        call parse_comma_fields(rhs, 12, fields, nf)
        cur_rs = ' '; ps_idx = 0
        if (nf >= 2) cur_rs = trim(fields(2))
      else if (index(line, 'IW Outlet Rating Curve=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_comma_fields(rhs, 12, fields, nf)
        call parse_i32_str(fields(1), np, ok)
        if (ok .and. np > 0 .and. nbc < MAX_BC .and. len_trim(cur_riv) > 0 .and. len_trim(cur_rs) > 0) then
          nbc = nbc + 1
          bcs(nbc)%kind = BC_OUTLET_RC
          bcs(nbc)%river = trim(cur_riv)
          bcs(nbc)%reach = trim(cur_rch)
          bcs(nbc)%rs    = trim(cur_rs)
          bcs(nbc)%n_pts = np
          allocate(bcs(nbc)%t_sec(np), bcs(nbc)%vals(np))
          call read_fixed8_rc_pairs(iu, np, bcs(nbc)%t_sec, bcs(nbc)%vals)
        end if
      else if (present(params)) then
        if (index(line, 'Pump Station=') == 1) then
          call parse_eq_val(line, rhs)
          call parse_comma_fields(rhs, 12, fields, nf)
          if (.not. allocated(params%pumps_1d)) allocate(params%pumps_1d(MAX_PUMP_1D))
          if (nf >= 1 .and. params%n_pumps_1d < MAX_PUMP_1D) then
            params%n_pumps_1d = params%n_pumps_1d + 1
            ps_idx = params%n_pumps_1d
            params%pumps_1d(ps_idx)%name = trim(fields(1))
          end if
        else if (index(line, 'Pump Station From=') == 1 .and. ps_idx > 0) then
          call parse_eq_val(line, rhs)
          call parse_comma_fields(rhs, 12, fields, nf)
          if (nf >= 3) then
            params%pumps_1d(ps_idx)%from_riv = trim(fields(1))
            params%pumps_1d(ps_idx)%from_rch = trim(fields(2))
            params%pumps_1d(ps_idx)%from_rs  = trim(fields(3))
          end if
        else if (index(line, 'Pump Station To=') == 1 .and. ps_idx > 0) then
          call parse_eq_val(line, rhs)
          call parse_comma_fields(rhs, 12, fields, nf)
          if (nf >= 3) then
            params%pumps_1d(ps_idx)%to_riv = trim(fields(1))
            params%pumps_1d(ps_idx)%to_rch = trim(fields(2))
            params%pumps_1d(ps_idx)%to_rs  = trim(fields(3))
          end if
        else if (index(line, 'Pump Station Group=') == 1 .and. ps_idx > 0) then
          call parse_eq_val(line, rhs)
          call parse_comma_fields(rhs, 12, fields, nf)
          if (nf >= 1) params%pumps_1d(ps_idx)%group_name = trim(fields(1))
        else if (index(line, 'Pump Station Group Pump=') == 1 .and. ps_idx > 0) then
          call parse_eq_val(line, rhs)
          call parse_comma_fields(rhs, 12, fields, nf)
          if (nf >= 3 .and. params%pumps_1d(ps_idx)%n_pumps < MAX_PUMPS_PER_STA) then
            params%pumps_1d(ps_idx)%n_pumps = params%pumps_1d(ps_idx)%n_pumps + 1
            p_idx = params%pumps_1d(ps_idx)%n_pumps
            params%pumps_1d(ps_idx)%pump_names(p_idx) = trim(fields(1))
            call parse_f64_str(fields(2), r1, ok);  if (ok)  params%pumps_1d(ps_idx)%ws_on(p_idx)  = r1
            call parse_f64_str(fields(3), r2, ok2); if (ok2) params%pumps_1d(ps_idx)%ws_off(p_idx) = r2
          end if
        else if (index(line, 'Pump Station Group HQ=') == 1 .and. ps_idx > 0) then
          call parse_eq_val(line, rhs)
          call parse_i32_str(rhs, np, ok)
          if (ok .and. np > 0) then
            allocate(flat(2*np))
            call read_fixed8_reals(iu, 2*np, flat)
            params%pumps_1d(ps_idx)%n_hq = min(np, MAX_PUMP_HQ)
            do k = 1, params%pumps_1d(ps_idx)%n_hq
              params%pumps_1d(ps_idx)%hq_head(k) = flat(2*k - 1)
              params%pumps_1d(ps_idx)%hq_flow(k) = flat(2*k)
            end do
            deallocate(flat)
          end if
        else if (index(line, 'Use Modified Puls Routing=') == 1) then
          call parse_eq_val(line, rhs)
          call parse_i32_str(rhs, ival, ok)
          if (ok .and. ival /= 0) params%use_modpuls = .true.
        else if (index(line, 'Modified Puls Routing Region=') == 1) then
          call parse_eq_val(line, rhs)
          call parse_comma_fields(rhs, 12, fields, nf)
          if (nf >= 2) then
            mp_riv = trim(fields(1))
            mp_rch = trim(fields(2))
          end if
        else if (index(line, 'Modified Puls Routing RC=') == 1) then
          call parse_eq_val(line, rhs)
          call parse_comma_fields(rhs, 12, fields, nf)
          if (nf >= 2) then
            call parse_i32_str(fields(1), np, ok)
            if (ok .and. np > 0) then
              if (.not. allocated(params%modpuls_rcs)) allocate(params%modpuls_rcs(MAX_MODPULS))
              if (params%n_modpuls < MAX_MODPULS) then
                params%n_modpuls = params%n_modpuls + 1
                mp_idx = params%n_modpuls
                params%modpuls_rcs(mp_idx)%river = trim(mp_riv)
                params%modpuls_rcs(mp_idx)%reach = trim(mp_rch)
                params%modpuls_rcs(mp_idx)%rs    = trim(fields(2))
                params%modpuls_rcs(mp_idx)%n_pts = np
                allocate(params%modpuls_rcs(mp_idx)%q_pts(np), params%modpuls_rcs(mp_idx)%z_pts(np))
                call read_fixed8_rc_pairs(iu, np, params%modpuls_rcs(mp_idx)%q_pts, params%modpuls_rcs(mp_idx)%z_pts)
              else
                allocate(flat(2*np))
                call read_fixed8_reals(iu, 2*np, flat)
                deallocate(flat)
              end if
            end if
          end if
        end if
      end if
    end do
  end subroutine parse_g_file

end module bfile_parser
