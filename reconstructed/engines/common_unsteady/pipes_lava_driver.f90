module pipes_lava_driver
  use iso_c_binding
  use iso_fortran_env, only: real64, int32
  use unsteady_hdf5_mod
  use bfile_parser
  implicit none

  type, bind(C) :: pipe_property_t
    integer(c_int32_t) :: info, conduit
    real(c_double) :: elevation
  end type pipe_property_t

  type :: pipe_table_t
    integer(int32), allocatable :: ranges(:,:)
    real(real64), allocatable :: values(:,:), elevation(:)
  end type pipe_table_t

  type :: pipe_mesh_t
    type(pipe_table_t) :: cells, faces
  end type pipe_mesh_t

  interface
    integer(c_int32_t) function read_pipe_properties(fid, path, length, faces, n, rows) &
        bind(C, name='un_h5_read_pipe_properties')
      import :: c_int32_t, c_char, pipe_property_t
      integer(c_int32_t), value :: fid, length, faces, n
      character(kind=c_char), intent(in) :: path(*)
      type(pipe_property_t), intent(out) :: rows(*)
    end function read_pipe_properties

    subroutine subgrid_face_properties(face, info, vals, length, default_n, level, area, perimeter, roughness, radius) bind(C)
      import :: c_int32_t, c_double
      integer(c_int32_t), value :: face
      integer(c_int32_t), intent(in) :: info(2,*)
      real(c_double), intent(in) :: vals(4,*)
      real(c_double), value :: length, default_n, level
      real(c_double), intent(out) :: area, perimeter, roughness, radius
    end subroutine subgrid_face_properties
  end interface

  ! Module-level 2D-to-Pipe coupling state (populated before run_fv2d area loop)
  logical, public :: p2d_active = .false.
  integer, public :: p2d_n_nodes = 0, p2d_n_steps = 0, p2d_n_conn = 0
  real(real64), public :: p2d_dt = 0.0d0
  real(real64), private :: p2d_output_dt = 0.0d0
  integer, allocatable, public :: p2d_conn_node(:), p2d_conn_area(:), p2d_conn_cell(:)
  logical, allocatable, public :: p2d_has_top(:), p2d_top_surch(:), p2d_has_side(:), p2d_side_surch(:)
  real(real64), allocatable, public :: p2d_top_el(:), p2d_top_oa(:), p2d_top_ocd(:), p2d_top_wl(:), p2d_top_wcd(:)
  real(real64), allocatable, public :: p2d_side_el(:), p2d_side_rise(:), p2d_side_span(:), p2d_side_ocd(:), p2d_side_wcd(:)
  real(real64), allocatable, public :: p2d_inlet_q(:, :)

contains

  subroutine clear_pipe_2d_coupling()
    p2d_active = .false.
    p2d_output_dt = 0.d0
    p2d_n_nodes = 0; p2d_n_steps = 0; p2d_n_conn = 0; p2d_dt = 0.0d0
    if (allocated(p2d_conn_node)) deallocate(p2d_conn_node, p2d_conn_area, p2d_conn_cell)
    if (allocated(p2d_has_top)) deallocate(p2d_has_top, p2d_top_surch, p2d_has_side, p2d_side_surch)
    if (allocated(p2d_top_el)) deallocate(p2d_top_el, p2d_top_oa, p2d_top_ocd, p2d_top_wl, p2d_top_wcd)
    if (allocated(p2d_side_el)) deallocate(p2d_side_el, p2d_side_rise, p2d_side_span, p2d_side_ocd, p2d_side_wcd)
    if (allocated(p2d_inlet_q)) deallocate(p2d_inlet_q)
  end subroutine clear_pipe_2d_coupling

  subroutine init_pipe_2d_coupling(fid, n_steps, dt, output_dt)
    integer(c_int32_t), intent(in) :: fid
    integer, intent(in) :: n_steps
    real(real64), intent(in) :: dt
    real(real64), optional, intent(in) :: output_dt

    integer, parameter :: MAX_NETS = 32, MAX_DEFS = 128
    integer(c_int32_t) :: ndims, d0, d1, rc, n_nets_c, n_all_nodes, n_all_cond
    integer(c_int32_t) :: n_top_defs, n_side_defs
    integer(c_int32_t), allocatable :: top_surch(:), side_surch(:)
    integer(c_int32_t), allocatable :: n_idx(:), c_idx(:), cn_id(:), ca_id(:), cc_id(:)
    integer(c_int32_t) :: n_ni, n_ci, n_co
    integer :: n_nets, k, j, d, tot_conn, off
    character(len=64) :: net_names64(MAX_NETS), top_nm64(MAX_DEFS), side_nm64(MAX_DEFS)
    character(len=64), allocatable :: node_top64(:), node_side64(:)
    character(len=32), allocatable :: n_name(:), n_sys(:)
    character(len=16), allocatable :: n_type(:), n_top(:)
    real(c_double), allocatable :: n_inv(:), n_area(:), n_ter(:), n_dep(:), n_top_el(:), n_side_el(:)
    real(c_double) :: t_oa(MAX_DEFS), t_ocd(MAX_DEFS), t_wl(MAX_DEFS), t_wcd(MAX_DEFS)
    real(c_double) :: s_ris(MAX_DEFS), s_spn(MAX_DEFS), s_ocd(MAX_DEFS), s_wcd(MAX_DEFS)
    character(len=64) :: s_in, s_def

    call clear_pipe_2d_coupling()
    if (.not. h5_path_exists(fid, 'Geometry/Pipe Networks')) return

    net_names64 = ' '
    n_nets_c = un_h5_enum_pipe_networks(fid, int(MAX_NETS, c_int32_t), net_names64)
    n_nets = int(n_nets_c)
    if (n_nets <= 0) return

    n_all_nodes = 0
    if (h5_path_exists(fid, 'Geometry/Pipe Nodes/Attributes')) then
      rc = h5_dims(fid, 'Geometry/Pipe Nodes/Attributes', ndims, d0, d1)
      if (rc == 0 .and. d0 > 0) n_all_nodes = d0
    end if
    n_all_cond = 0
    if (h5_path_exists(fid, 'Geometry/Pipe Conduits/Attributes')) then
      rc = h5_dims(fid, 'Geometry/Pipe Conduits/Attributes', ndims, d0, d1)
      if (rc == 0 .and. d0 > 0) n_all_cond = d0
    end if
    if (n_all_nodes <= 1) return

    allocate(n_name(n_all_nodes), n_sys(n_all_nodes), n_type(n_all_nodes), n_top(n_all_nodes))
    allocate(n_inv(n_all_nodes), n_area(n_all_nodes), n_ter(n_all_nodes), n_dep(n_all_nodes))
    n_all_nodes = un_h5_read_pipe_nodes(fid, n_all_nodes, n_name, n_sys, n_type, n_top, n_inv, n_area, n_ter, n_dep)

    allocate(node_top64(n_all_nodes), node_side64(n_all_nodes))
    allocate(n_top_el(n_all_nodes), n_side_el(n_all_nodes))
    node_top64 = ' '; node_side64 = ' '
    n_top_el = 0.0d0; n_side_el = 0.0d0
    rc = un_h5_read_pipe_inlet_attrs(fid, n_all_nodes, node_top64, node_side64, n_top_el, n_side_el)

    allocate(top_surch(MAX_DEFS), side_surch(MAX_DEFS))
    top_nm64 = ' '; side_nm64 = ' '; top_surch = 0; side_surch = 0
    t_oa = 0.0d0; t_ocd = 0.67d0; t_wl = 0.0d0; t_wcd = 3.0d0
    s_ris = 0.0d0; s_spn = 0.0d0; s_ocd = 0.67d0; s_wcd = 3.0d0
    n_top_defs = un_h5_read_top_inlet_defs(fid, int(MAX_DEFS, c_int32_t), top_nm64, t_oa, t_ocd, t_wl, t_wcd, top_surch)
    n_side_defs = un_h5_read_side_inlet_defs(fid, int(MAX_DEFS, c_int32_t), side_nm64, s_ris, s_spn, s_ocd, s_wcd, side_surch)

    p2d_n_nodes = int(n_all_nodes)
    p2d_n_steps = max(1, n_steps)
    p2d_dt = dt
    if (present(output_dt)) p2d_output_dt = output_dt
    allocate(p2d_has_top(p2d_n_nodes), p2d_top_surch(p2d_n_nodes), p2d_has_side(p2d_n_nodes), p2d_side_surch(p2d_n_nodes))
    allocate(p2d_top_el(p2d_n_nodes), p2d_top_oa(p2d_n_nodes), p2d_top_ocd(p2d_n_nodes), p2d_top_wl(p2d_n_nodes), p2d_top_wcd(p2d_n_nodes))
    allocate(p2d_side_el(p2d_n_nodes), p2d_side_rise(p2d_n_nodes), p2d_side_span(p2d_n_nodes), p2d_side_ocd(p2d_n_nodes), p2d_side_wcd(p2d_n_nodes))
    allocate(p2d_inlet_q(p2d_n_nodes, p2d_n_steps))

    p2d_has_top = .false.; p2d_top_surch = .false.; p2d_has_side = .false.; p2d_side_surch = .false.
    p2d_top_el = 0.0d0; p2d_top_oa = 0.0d0; p2d_top_ocd = 0.67d0; p2d_top_wl = 0.0d0; p2d_top_wcd = 3.0d0
    p2d_side_el = 0.0d0; p2d_side_rise = 0.0d0; p2d_side_span = 0.0d0; p2d_side_ocd = 0.67d0; p2d_side_wcd = 3.0d0
    p2d_inlet_q = 0.0d0

    do j = 1, p2d_n_nodes
      s_in = adjustl(node_top64(j))
      if (len_trim(s_in) > 0) then
        do d = 1, max(0, int(n_top_defs))
          s_def = adjustl(top_nm64(d))
          if (trim(s_in) == trim(s_def)) then
            p2d_has_top(j) = .true.
            p2d_top_surch(j) = (top_surch(d) /= 0)
            p2d_top_el(j) = merge(dble(n_ter(j)), dble(n_top_el(j)), n_top_el(j) /= n_top_el(j))
            p2d_top_oa(j) = max(0.0d0, dble(t_oa(d)))
            p2d_top_ocd(j) = max(0.0d0, dble(t_ocd(d)))
            p2d_top_wl(j) = max(0.0d0, dble(t_wl(d)))
            p2d_top_wcd(j) = max(0.0d0, dble(t_wcd(d)))
            exit
          end if
        end do
      end if
      s_in = adjustl(node_side64(j))
      if (len_trim(s_in) > 0) then
        do d = 1, max(0, int(n_side_defs))
          s_def = adjustl(side_nm64(d))
          if (trim(s_in) == trim(s_def)) then
            p2d_has_side(j) = .true.
            p2d_side_surch(j) = (side_surch(d) /= 0)
            p2d_side_el(j) = merge(dble(n_ter(j)), dble(n_side_el(j)), n_side_el(j) /= n_side_el(j))
            p2d_side_rise(j) = max(0.0d0, dble(s_ris(d)))
            p2d_side_span(j) = max(0.0d0, dble(s_spn(d)))
            p2d_side_ocd(j) = max(0.0d0, dble(s_ocd(d)))
            p2d_side_wcd(j) = max(0.0d0, dble(s_wcd(d)))
            exit
          end if
        end do
      end if
    end do

    allocate(n_idx(n_all_nodes), c_idx(max(1, int(n_all_cond))))
    allocate(cn_id(n_all_nodes), ca_id(n_all_nodes), cc_id(n_all_nodes))
    tot_conn = 0
    do k = 1, n_nets
      s_in = adjustl(net_names64(k))
      n_ni = 0; n_ci = 0; n_co = 0
      rc = un_h5_read_pipe_net_map(fid, trim(s_in), int(len_trim(s_in), c_int32_t), &
           n_all_nodes, max(1_int32, n_all_cond), n_ni, n_idx, n_ci, c_idx, n_co, cn_id, ca_id, cc_id)
      if (rc == 0 .and. n_co > 0) tot_conn = tot_conn + int(n_co)
    end do

    if (tot_conn > 0) then
      p2d_n_conn = tot_conn
      allocate(p2d_conn_node(tot_conn), p2d_conn_area(tot_conn), p2d_conn_cell(tot_conn))
      off = 0
      do k = 1, n_nets
        s_in = adjustl(net_names64(k))
        n_ni = 0; n_ci = 0; n_co = 0
        rc = un_h5_read_pipe_net_map(fid, trim(s_in), int(len_trim(s_in), c_int32_t), &
             n_all_nodes, max(1_int32, n_all_cond), n_ni, n_idx, n_ci, c_idx, n_co, cn_id, ca_id, cc_id)
        if (rc == 0 .and. n_co > 0) then
          do j = 1, int(n_co)
            p2d_conn_node(off + j) = int(cn_id(j))
            p2d_conn_area(off + j) = int(ca_id(j))
            p2d_conn_cell(off + j) = int(cc_id(j))
          end do
          off = off + int(n_co)
        end if
      end do
      p2d_active = .true.
    end if

    deallocate(n_name, n_sys, n_type, n_top, n_inv, n_area, n_ter, n_dep)
    deallocate(node_top64, node_side64, n_top_el, n_side_el, top_surch, side_surch)
    deallocate(n_idx, c_idx, cn_id, ca_id, cc_id)
  end subroutine init_pipe_2d_coupling

  subroutine eval_pipe_inlet_capture(conn_idx, z_cell, g, q_inl, dq_dz)
    integer, intent(in) :: conn_idx
    real(real64), intent(in) :: z_cell, g
    real(real64), intent(out) :: q_inl, dq_dz
    integer :: p
    real(real64) :: h, qw, qo, dqw, dqo, heff

    q_inl = 0.0d0; dq_dz = 0.0d0
    if (.not. p2d_active .or. conn_idx < 1 .or. conn_idx > p2d_n_conn) return
    p = p2d_conn_node(conn_idx)
    if (p < 1 .or. p > p2d_n_nodes) return

    if (p2d_has_top(p) .and. (.not. p2d_top_surch(p))) then
      h = z_cell - p2d_top_el(p)
      if (h > 1.0d-6) then
        qw = p2d_top_wcd(p) * p2d_top_wl(p) * h * sqrt(h)
        dqw = 1.5d0 * qw / h
        qo = p2d_top_ocd(p) * p2d_top_oa(p) * sqrt(2.0d0 * g * h)
        dqo = 0.5d0 * qo / h
        if (qw <= qo .or. p2d_top_oa(p) <= 0.0d0) then
          q_inl = q_inl + qw; dq_dz = dq_dz + dqw
        else
          q_inl = q_inl + qo; dq_dz = dq_dz + dqo
        end if
      end if
    end if

    if (p2d_has_side(p) .and. (.not. p2d_side_surch(p))) then
      h = z_cell - p2d_side_el(p)
      if (h > 1.0d-6) then
        qw = p2d_side_wcd(p) * p2d_side_span(p) * h * sqrt(h)
        dqw = 1.5d0 * qw / h
        heff = max(1.0d-6, h - 0.5d0 * min(h, p2d_side_rise(p)))
        qo = p2d_side_ocd(p) * (p2d_side_rise(p) * p2d_side_span(p)) * sqrt(2.0d0 * g * heff)
        dqo = 0.5d0 * qo / heff
        if (qw <= qo .or. p2d_side_rise(p) <= 0.0d0) then
          q_inl = q_inl + qw; dq_dz = dq_dz + dqw
        else
          q_inl = q_inl + qo; dq_dz = dq_dz + dqo
        end if
      end if
    end if
  end subroutine eval_pipe_inlet_capture

  pure real(real64) function pump_ramp_step(running, cur_frac, dt, startup_sec, shutdown_sec) result(nxt)
    !! HEC-RAS pump start-up / shut-down linear capacity ramp in [0, 1].
    logical, intent(in) :: running
    real(real64), intent(in) :: cur_frac, dt, startup_sec, shutdown_sec
    if (running) then
      if (startup_sec > 1.0d-3) then
        nxt = min(1.0d0, max(0.0d0, cur_frac) + dt / startup_sec)
      else
        nxt = 1.0d0
      end if
    else
      if (shutdown_sec > 1.0d-3) then
        nxt = max(0.0d0, min(1.0d0, cur_frac) - dt / shutdown_sec)
      else
        nxt = 0.0d0
      end if
    end if
  end function pump_ramp_step

  subroutine step_pump_outlet_cell(nv, ve_z, ve_v, surf_area, nf, fa_z, fa_a, fa_wp, fa_n, d_lr, &
                                   phi_u, q_in, dt, vol_cur, z_cur)
    !! 1-cell subgrid mass balance for a pump discharging into a 2D outlet cell:
    !! accumulates pump inflow in the cell V-E curve and drains across its lowest
    !! internal neighbor face by Manning's equation once stage exceeds face min elevation.
    integer, intent(in) :: nv, nf
    real(real64), intent(in) :: ve_z(:), ve_v(:), surf_area
    real(real64), intent(in) :: fa_z(:), fa_a(:), fa_wp(:), fa_n(:), d_lr, phi_u, q_in, dt
    real(real64), intent(inout) :: vol_cur, z_cur
    integer :: k
    real(real64) :: w, af, wpf, nf_v, rf, kf, s_out, q_out

    q_out = 0.0d0
    if (nf >= 2 .and. d_lr > 1.0d-3) then
      if (z_cur > fa_z(1) + 1.0d-5) then
        if (z_cur >= fa_z(nf)) then
          af = fa_a(nf) + max(1.0d0, fa_wp(nf)) * (z_cur - fa_z(nf))
          wpf = max(1.0d-3, fa_wp(nf))
          nf_v = max(0.005d0, fa_n(nf))
        else
          af = 0.0d0; wpf = 1.0d0; nf_v = 0.04d0
          do k = 1, nf - 1
            if (z_cur >= fa_z(k) .and. z_cur <= fa_z(k + 1)) then
              w = (z_cur - fa_z(k)) / max(1.0d-9, fa_z(k + 1) - fa_z(k))
              af = (1.0d0 - w) * fa_a(k) + w * fa_a(k + 1)
              if (k == 1 .and. fa_a(1) <= 1.0d-12 .and. fa_wp(1) <= 1.0d-12) then
                wpf = max(1.0d-3, fa_wp(2))
              else
                wpf = max(1.0d-3, (1.0d0 - w) * fa_wp(k) + w * fa_wp(k + 1))
              end if
              nf_v = max(0.005d0, (1.0d0 - w) * fa_n(k) + w * fa_n(k + 1))
              exit
            end if
          end do
        end if
        if (af > 1.0d-6) then
          rf = af / wpf
          kf = (phi_u / nf_v) * af * (rf ** (2.0d0 / 3.0d0))
          s_out = max(1.0d-4, (z_cur - fa_z(1)) / d_lr)
          q_out = kf * sqrt(s_out)
        end if
      end if
    end if

    vol_cur = max(0.0d0, vol_cur + (q_in - q_out) * dt)
    if (nv < 2) return
    if (vol_cur <= ve_v(1)) then
      z_cur = ve_z(1)
    else if (vol_cur >= ve_v(nv)) then
      z_cur = ve_z(nv) + (vol_cur - ve_v(nv)) / max(1.0d0, surf_area)
    else
      do k = 1, nv - 1
        if (vol_cur >= ve_v(k) .and. vol_cur <= ve_v(k + 1)) then
          w = (vol_cur - ve_v(k)) / max(1.0d-12, ve_v(k + 1) - ve_v(k))
          z_cur = (1.0d0 - w) * ve_z(k) + w * ve_z(k + 1)
          exit
        end if
      end do
    end if
  end subroutine step_pump_outlet_cell

  subroutine pipe_geom_props(is_circ, D, W, y, a_full, b_slot, phi_u, mann, area, top_w, conv_k)
    logical, intent(in) :: is_circ
    real(real64), intent(in) :: D, W, y, a_full, b_slot, phi_u, mann
    real(real64), intent(out) :: area, top_w, conv_k
    real(real64), parameter :: PI = 3.141592653589793d0
    real(real64) :: yc, cval, theta, wp, rad

    yc = max(1.0d-4, y)
    if (yc >= D) then
      area = a_full + b_slot * (yc - D)
      top_w = b_slot
      if (is_circ) then
        wp = PI * D
      else
        wp = 2.0d0 * (D + W)
      end if
    else if (is_circ) then
      cval = max(-1.0d0, min(1.0d0, 1.0d0 - 2.0d0 * yc / max(1.0d-4, D)))
      theta = 2.0d0 * acos(cval)
      area = 0.125d0 * D * D * (theta - sin(theta))
      wp = 0.5d0 * D * theta
      top_w = max(b_slot, D * sin(0.5d0 * theta))
    else
      area = W * yc
      wp = W + 2.0d0 * yc
      top_w = W
    end if
    area = max(1.0d-6, area)
    wp = max(1.0d-4, wp)
    rad = area / wp
    conv_k = (phi_u / max(0.005d0, mann)) * area * (rad ** 0.6666667d0)
  end subroutine pipe_geom_props

  subroutine pipe_segment_flux(is_circ, D, W, a_full, b_slot, phi_u, mann, kloss, dx, g, dt, &
                               has_flap, z1, z2, h1, h2, q_old, q_new, c_cond)
    !! Closed-form implicit momentum flux for a single conduit sub-segment [z1, z2] of length dx.
    logical, intent(in) :: is_circ, has_flap
    real(real64), intent(in) :: D, W, a_full, b_slot, phi_u, mann, kloss, dx, g, dt
    real(real64), intent(in) :: z1, z2, h1, h2, q_old
    real(real64), intent(out) :: q_new, c_cond
    real(real64) :: y1, y2, y_mid, area_e, top_e, conv_e, c0_e, r_fric, b_rhs, q_abs

    y1 = max(0.0d0, h1 - z1)
    y2 = max(0.0d0, h2 - z2)
    if ((h1 >= h2 .and. y1 <= 1.0d-4) .or. &
        (h2 > h1 .and. (y2 <= 1.0d-4 .or. has_flap))) then
      q_new = 0.0d0
      c_cond = 0.0d0
      return
    end if
    if (h1 >= h2) then
      y_mid = merge(0.5d0 * (y1 + y2), y1, h2 >= z1)
    else
      y_mid = merge(0.5d0 * (y1 + y2), y2, h1 >= z2)
    end if
    call pipe_geom_props(is_circ, D, W, y_mid, a_full, b_slot, phi_u, mann, area_e, top_e, conv_e)
    c0_e = g * area_e * dt / max(1.0d-3, dx)
    r_fric = g * area_e * dt / max(1.0d-6, conv_e * conv_e) + &
             kloss * dt / max(1.0d-6, 2.0d0 * max(1.0d-3, dx) * area_e)
    b_rhs = q_old + c0_e * (h1 - h2)
    q_abs = 2.0d0 * abs(b_rhs) / (1.0d0 + sqrt(1.0d0 + 4.0d0 * r_fric * abs(b_rhs)))
    q_new = sign(q_abs, b_rhs)
    if ((has_flap .and. q_new < 0.0d0) .or. &
        (q_new > 0.0d0 .and. y1 <= 1.0d-4) .or. &
        (q_new < 0.0d0 .and. y2 <= 1.0d-4)) then
      q_new = 0.0d0
      c_cond = 0.0d0
    else
      c_cond = c0_e / (1.0d0 + 2.0d0 * r_fric * q_abs)
    end if
  end subroutine pipe_segment_flux

  subroutine condense_pipe_tridiag(k_int, diag, off_c, rhs_r, c_u, c_v, xr, xu, xv)
    !! O(K) Thomas elimination for SPD tridiagonal internal conduit sub-nodes with 3 RHS vectors:
    !!   T * xr = rhs_r,   T * xu = c_u * e_1,   T * xv = c_v * e_K
    !! where T(m,m)=diag(m), T(m,m+1)=T(m+1,m)=-off_c(m+1) for m=1..k_int-1.
    integer, intent(in) :: k_int
    real(real64), intent(in) :: diag(k_int), off_c(k_int + 1), rhs_r(k_int), c_u, c_v
    real(real64), intent(out) :: xr(k_int), xu(k_int), xv(k_int)
    real(real64) :: d_work(k_int), fac
    integer :: m

    if (k_int <= 0) return
    d_work(1) = max(1.0d-12, diag(1))
    xr(1) = rhs_r(1)
    xu(1) = c_u
    xv(1) = 0.0d0
    if (k_int == 1) xv(1) = c_v

    do m = 2, k_int
      fac = -off_c(m) / d_work(m - 1)
      d_work(m) = max(1.0d-12, diag(m) - fac * (-off_c(m)))
      xr(m) = rhs_r(m) - fac * xr(m - 1)
      xu(m) = -fac * xu(m - 1)
      xv(m) = merge(c_v, 0.0d0, m == k_int) - fac * xv(m - 1)
    end do

    xr(k_int) = xr(k_int) / d_work(k_int)
    xu(k_int) = xu(k_int) / d_work(k_int)
    xv(k_int) = xv(k_int) / d_work(k_int)
    do m = k_int - 1, 1, -1
      xr(m) = (xr(m) + off_c(m + 1) * xr(m + 1)) / d_work(m)
      xu(m) = (xu(m) + off_c(m + 1) * xu(m + 1)) / d_work(m)
      xv(m) = (xv(m) + off_c(m + 1) * xv(m + 1)) / d_work(m)
    end do
  end subroutine condense_pipe_tridiag

  subroutine solve_dense_linear(n, a, b, x)
    integer, intent(in) :: n
    real(real64), intent(inout) :: a(n, n), b(n)
    real(real64), intent(out) :: x(n)
    integer :: i, j, k, piv
    real(real64) :: maxv, tmp, fac

    x = 0.0d0
    if (n <= 0) return
    do k = 1, n - 1
      piv = k
      maxv = abs(a(k, k))
      do i = k + 1, n
        if (abs(a(i, k)) > maxv) then
          maxv = abs(a(i, k)); piv = i
        end if
      end do
      if (piv /= k) then
        do j = k, n
          tmp = a(k, j); a(k, j) = a(piv, j); a(piv, j) = tmp
        end do
        tmp = b(k); b(k) = b(piv); b(piv) = tmp
      end if
      if (abs(a(k, k)) < 1.0d-14) cycle
      do i = k + 1, n
        fac = a(i, k) / a(k, k)
        if (abs(fac) < 1.0d-15) cycle
        do j = k + 1, n
          a(i, j) = a(i, j) - fac * a(k, j)
        end do
        b(i) = b(i) - fac * b(k)
      end do
    end do
    do i = n, 1, -1
      tmp = b(i)
      do j = i + 1, n
        tmp = tmp - a(i, j) * x(j)
      end do
      if (abs(a(i, i)) > 1.0d-14) then
        x(i) = tmp / a(i, i)
      else
        x(i) = 0.0d0
      end if
    end do
  end subroutine solve_dense_linear

  logical function load_pipe_table(fid, path, table, conduit) result(loaded)
    use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
    integer(int32), intent(in) :: fid
    character(len=*), intent(in) :: path
    type(pipe_table_t), intent(out) :: table
    integer, allocatable, optional, intent(out) :: conduit(:)
    type(pipe_property_t), allocatable :: records(:)
    integer(int32), allocatable :: info(:,:)
    real(real64), allocatable :: values(:,:)
    integer :: nd, n, cols, status, rows, i, lo, hi, axis
    logical :: faces

    loaded = .false.
    faces = present(conduit)
    status = h5_dims(fid, path, nd, n, cols)
    if (status /= 0 .or. nd /= 1 .or. n < 1) return
    allocate(records(n))
    status = read_pipe_properties(fid, path, len_trim(path), merge(1,0,faces), n, records)
    if (status /= n) return
    if (.not. all(ieee_is_finite(records%elevation))) return
    status = h5_dims(fid, path//' Info', nd, rows, cols)
    if (status /= 0 .or. nd /= 2 .or. rows < 1 .or. cols /= 2) return
    if (any(records%info < 0) .or. any(records%info >= rows)) return
    allocate(info(2,rows))
    status = h5_read_i32(fid, path//' Info', info, size(info))
    if (status /= size(info)) return
    status = h5_dims(fid, path//' Values', nd, rows, cols)
    if (status /= 0 .or. nd /= 2 .or. rows < 2 .or. cols /= merge(6,2,faces)) return
    allocate(values(cols,rows))
    status = h5_read_f64(fid, path//' Values', values, size(values))
    if (status /= size(values)) return
    ! Pipe faces also store top width and an auxiliary property at the
    ! crown. Only depth, area, perimeter and Manning n enter conveyance.
    if (faces) then
      table%values = values([1,2,3,6],:)
      if (any(records%conduit < 0)) return
      conduit = records%conduit + 1
    else
      call move_alloc(values,table%values)
    end if
    if (.not. all(ieee_is_finite(table%values))) return
    axis = merge(1,2,faces)
    do i = 1, size(info,2)
      if (info(1,i) < 0 .or. info(2,i) < 2) return
      if (info(1,i) > rows-info(2,i)) return
      lo = info(1,i)+1
      hi = info(1,i)+info(2,i)
      if (any(table%values(axis,lo+1:hi) <= table%values(axis,lo:hi-1))) return
      if (.not. faces .and. any(table%values(1,lo+1:hi) < table%values(1,lo:hi-1))) return
    end do
    table%ranges = info(:,records%info+1)
    table%elevation = records%elevation
    loaded = .true.
  end function load_pipe_table

  subroutine load_diffusion_network(fid, name, net, network_count, mesh, node_map, pipe_map, node_cell, first_cell, first_face, segments)
    integer(int32), intent(in) :: fid
    character(len=*), intent(in) :: name
    integer, intent(in) :: net, network_count, node_map(:), pipe_map(:)
    type(pipe_mesh_t), intent(out) :: mesh
    integer, intent(inout) :: node_cell(:), first_cell(:), first_face(:), segments(:)
    character(len=*), parameter :: plan = 'Plan Data/Plan Parameters'
    real(real64) :: theta
    character(len=64) :: setting
    character(len=:), allocatable :: path
    integer, allocatable :: conduit(:), owner(:,:), cell_start(:), face_start(:), nc(:), nf(:), junction(:)
    integer :: status, row, i, j, pipe, node, n, nd, cols

    ! The plan may list networks in a different order than the geometry.
    i = net
    do row = 1, network_count
      status = h5_attr_str(fid, plan, 'PS Names', setting, row)
      if (status /= 0) exit
      if (str_ieq(setting, name)) then
        i = row
        exit
      end if
    end do
    status = h5_attr_str(fid, plan, 'PS Equation Set', setting, i)
    if (status /= 0) return
    if (.not. str_ieq(setting,'Diffusion Wave') .and. .not. str_ieq(setting,'DWE')) return
    status = h5_attr_f64(fid, plan, 'PS Theta', theta, i)
    if (status == 0) then
      if (theta /= 1.d0) return
    end if
    path = 'Geometry/Pipe Networks/'//trim(name)//'/'
    if (.not. load_pipe_table(fid, path//'Cell Property Table', mesh%cells)) return
    if (.not. load_pipe_table(fid, path//'Face Property Table', mesh%faces, conduit)) return
    status = h5_dims(fid, path//'Cells Node and Conduit IDs', nd, n, cols)
    if (status /= 0 .or. nd /= 2 .or. n /= size(mesh%cells%elevation) .or. cols /= 2) return
    allocate(owner(2,n))
    status = h5_read_i32(fid, path//'Cells Node and Conduit IDs', owner, size(owner))
    if (status /= size(owner)) return

    ! Only publish complete chains. A missing or inconsistent table keeps
    ! the analytical section solver for this network, including older files.
    allocate(cell_start(size(pipe_map)), face_start(size(pipe_map)), nc(size(pipe_map)), nf(size(pipe_map)))
    allocate(junction(size(node_map)))
    cell_start = 0
    face_start = 0
    nc = 0
    nf = 0
    junction = 0
    do row = 1, n
      pipe = owner(2,row)+1
      if (pipe == 0) then
        node = owner(1,row)+1
        if (node < 1 .or. node > size(node_map)) return
        if (node_map(node) == 0 .or. junction(node) /= 0) return
        junction(node) = row
      else
        if (pipe < 1 .or. pipe > size(pipe_map)) return
        if (pipe_map(pipe) == 0) return
        if (nc(pipe) == 0) cell_start(pipe) = row
        if (row /= cell_start(pipe)+nc(pipe)) return
        nc(pipe) = nc(pipe)+1
      end if
    end do
    do row = 1, size(conduit)
      pipe = conduit(row)
      if (pipe < 1 .or. pipe > size(pipe_map)) return
      if (pipe_map(pipe) == 0) return
      if (nf(pipe) == 0) face_start(pipe) = row
      if (row /= face_start(pipe)+nf(pipe)) return
      nf(pipe) = nf(pipe)+1
    end do
    if (any(nf /= nc+1 .and. (nc > 0 .or. nf > 0))) return
    do i = 1, size(junction)
      if (node_map(i) > 0) node_cell(node_map(i)) = junction(i)
    end do
    do i = 1, size(pipe_map)
      j = pipe_map(i)
      if (j == 0 .or. nf(i) == 0) cycle
      first_cell(j) = cell_start(i)
      first_face(j) = face_start(i)
      segments(j) = nf(i)
    end do
  end subroutine load_diffusion_network

  pure subroutine pipe_storage(table, cell, stage, extra_area, volume, slope)
    type(pipe_table_t), intent(in) :: table
    integer, intent(in) :: cell
    real(real64), intent(in) :: stage, extra_area
    real(real64), intent(out) :: volume, slope
    real(real64) :: depth
    integer :: lo, hi

    depth = max(0.d0, stage-table%elevation(cell))
    lo = table%ranges(1,cell)+1
    hi = lo+table%ranges(2,cell)-1
    associate (v => table%values)
      if (depth > v(2,hi)) then
        slope = extra_area
        volume = v(1,hi)+slope*(depth-v(2,hi))
        return
      end if
      do while (lo < hi-1)
        if (v(2,lo+1) >= depth) exit
        lo = lo+1
      end do
      slope = (v(1,lo+1)-v(1,lo))/(v(2,lo+1)-v(2,lo))
      volume = v(1,lo)+slope*(depth-v(2,lo))
    end associate
  end subroutine pipe_storage

  real(real64) function pipe_conductance(table, face, head, tail, width, mann, phi, loss, dx, g) result(coef)
    type(pipe_table_t), intent(in) :: table
    integer, intent(in) :: face
    real(real64), intent(in) :: head, tail, width, mann, phi, loss, dx, g
    real(real64) :: depth, area, perimeter, roughness, radius, conveyance, resistance, slope
    coef = 0.d0
    depth = max(head,tail)-table%elevation(face)
    if (depth <= 0.d0) return
    call subgrid_face_properties(face-1, table%ranges, table%values, width, mann, depth, &
                                 area, perimeter, roughness, radius)
    if (area <= 1.d-9 .or. radius <= 0.d0) return
    conveyance = (phi/roughness)*area*radius**(2.d0/3.d0)
    resistance = dx/conveyance**2 + loss/(2.d0*g*area**2)
    slope = max(1.d-5*dx, abs(head-tail))
    coef = 1.d0/sqrt(slope*resistance)
  end function pipe_conductance

  subroutine run_pipe_networks_if_present(fid, params, bcs, nbc, err_flag)
    integer(c_int32_t), intent(in) :: fid
    type(sim_params_t), intent(in) :: params
    type(hydro_bc_t), intent(in) :: bcs(MAX_BC)
    integer, intent(in) :: nbc
    integer, intent(out) :: err_flag

    integer, parameter :: MAX_NETS = 32, MAX_PS = 32, MAX_PPTS = 512
    real(real64), parameter :: PI = 3.141592653589793d0
    integer(c_int32_t) :: ndims, d0, d1, rc, n_all_nodes, n_all_cond, n_nets_c
    integer(c_int32_t) :: n_ps_c, n_ppts_c, ps_cstart(MAX_PS), ps_ccnt(MAX_PS)
    integer(c_int32_t) :: n_ni, n_ci, n_co
    integer(c_int32_t), allocatable :: c_flap(:), perm_n(:), perm_c(:), cn_id(:), ca_id(:), cc_id(:), pcell_ncid(:, :)
    integer :: n_nets, nj, np, n_steps, out_stride, n_out, out_idx, step, i, j, k, it
    integer :: u1, u2, precip_idx, n_ps, ip, b_pos, ic_p, n_pcells, m_seg, k_int, m_idx, tot_sh, tot_sq
    real(real64) :: duration, output_interval
    real(real64) :: dt, t_curr, rain_in_hr, rain_fts, catch_area, phi_u, g, dx_s, kl_s, dx_target, z_a, z_b
    real(real64) :: y1, y2, y_m, c_e, q_base, q_e, z_ds_est, h_head, q_p, dh_m, max_dh_it
    real(real64) :: a1_e, t1_e, k1_e, a2_e, t2_e, k2_e, h_abv
    logical :: has_top_inlet, is_c
    integer, parameter :: max_analytical_segments = 20
    integer :: max_segments, cell
    type(pipe_mesh_t), allocatable :: mesh(:)
    integer, allocatable :: node_cell(:), pipe_map(:), first_cell(:), first_face(:)
    real(real64), allocatable :: loc_h(:), loc_z(:), loc_q(:), loc_c(:), loc_rr(:), loc_diag(:)
    real(real64), allocatable :: loc_v(:), loc_s(:), loc_xr(:), loc_xu(:), loc_xv(:), diffusion_cf(:)

    character(len=64) :: net_names64(MAX_NETS), ps_inlet64(MAX_PS), ps_out64(MAX_PS)
    character(len=32), allocatable :: sys_names(:)
    logical, allocatable :: active(:), p_is_circ(:), p_has_flap(:), ps_running(:)
    integer, allocatable :: junc_ptr(:), pipe_ptr(:), j_orig(:), ps_node(:), ps_net(:)
    integer, allocatable :: p_nseg(:), p_h_off(:), p_q_off(:)
    real(real64), allocatable :: ps_z_ds(:), ps_frac(:), ps_out_vol(:), ps_out_surf(:), ps_fa_dlr(:)
    integer, allocatable :: ps_ve_n(:), ps_fa_n(:)
    real(real64), allocatable :: ps_ve_z(:, :), ps_ve_v(:, :)
    real(real64), allocatable :: ps_fa_z(:, :), ps_fa_a(:, :), ps_fa_wp(:, :), ps_fa_nm(:, :)
    integer, parameter :: MAX_PS_TAB = 64
    real(c_double) :: ps_on(MAX_PS), ps_off(MAX_PS), ps_startup(MAX_PS), ps_shutdown(MAX_PS)
    integer(c_int32_t) :: ps_out_cell(MAX_PS)
    real(c_float) :: ps_chead(MAX_PPTS), ps_cflow(MAX_PPTS)
    real(c_float), allocatable :: ds_minz(:), ds_surf(:), ds_ve_v(:, :), ds_fa_v(:, :), pcell_minz(:)
    real(c_double), allocatable :: ds_cxy(:, :)
    integer(c_int32_t), allocatable :: ds_ve_i(:, :), ds_fc(:, :), ds_fa_i(:, :)
    integer :: oc_idx, oc_nr, oc_nf, oc_f, oc_cL, oc_cR, oc_best_f, oc_i0, oc_np, oc_k
    real(real64) :: oc_best_z, oc_d_lr

    character(len=32), allocatable :: n_name(:), n_sys(:), c_name(:), c_sys(:), c_us(:), c_ds(:)
    character(len=16), allocatable :: n_type(:), n_top(:), c_shp(:)
    real(c_double), allocatable :: n_inv(:), n_area(:), n_ter(:), n_dep(:)
    real(c_double), allocatable :: c_len(:), c_ris(:), c_spn(:), c_man(:), c_z1(:), c_z2(:), c_ke(:), c_kx(:)
    real(c_double), allocatable :: c_us_off(:), c_ds_off(:)
    integer, allocatable :: node_map(:), out_deg(:)

    double precision, allocatable :: j_area(:), j_qlat(:), j_wse(:), j_wse_old(:), j_inv(:), j_cmin(:), j_ter(:), j_catch(:), j_inl(:)
    integer, allocatable :: p_j1(:), p_j2(:)
    double precision, allocatable :: p_len(:), p_ris(:), p_spn(:), p_wslot(:), p_afull(:), p_z1(:), p_z2(:), p_kloss(:), p_mann(:)
    double precision, allocatable :: p_q(:), p_q_old(:), p_q_us(:)
    double precision, allocatable :: sub_h(:), sub_h_old(:), sub_z(:), sub_v_old(:), sub_q(:), sub_q_old(:)
    double precision, allocatable :: sub_xr(:), sub_xu(:), sub_xv(:)
    real(real64), allocatable :: mat(:, :), rhs_v(:), dh_v(:), s_node(:), q_pump_n(:), v_node_old(:), v_node_cur(:)
    real(c_float), allocatable :: out_j(:,:), out_inl(:,:), out_q(:,:), out_q_us(:,:)
    real(c_float), allocatable :: out_perm_j(:,:), out_perm_i(:,:), out_perm_q(:,:), out_perm_qu(:,:)
    character(len=128) :: p_out_base
    character(len=64) :: s_ps_n
    character(len=32) :: s1, s2

    err_flag = 0
    if (.not. h5_path_exists(fid, 'Geometry/Pipe Networks')) return

    g = params%g_acc
    phi_u = merge(1.0d0, 1.4859d0, params%is_si)
    net_names64 = ' '
    n_nets_c = un_h5_enum_pipe_networks(fid, int(MAX_NETS, c_int32_t), net_names64)
    n_nets = int(n_nets_c)
    if (n_nets <= 0) return

    n_all_nodes = 0
    if (h5_path_exists(fid, 'Geometry/Pipe Nodes/Attributes')) then
      rc = h5_dims(fid, 'Geometry/Pipe Nodes/Attributes', ndims, d0, d1)
      if (rc == 0 .and. d0 > 0) n_all_nodes = d0
    else if (h5_path_exists(fid, 'Geometry/Pipe Networks/Nodes/Attributes')) then
      rc = h5_dims(fid, 'Geometry/Pipe Networks/Nodes/Attributes', ndims, d0, d1)
      if (rc == 0 .and. d0 > 0) n_all_nodes = d0
    end if

    n_all_cond = 0
    if (h5_path_exists(fid, 'Geometry/Pipe Conduits/Attributes')) then
      rc = h5_dims(fid, 'Geometry/Pipe Conduits/Attributes', ndims, d0, d1)
      if (rc == 0 .and. d0 > 0) n_all_cond = d0
    else if (h5_path_exists(fid, 'Geometry/Pipe Networks/Pipes/Attributes')) then
      rc = h5_dims(fid, 'Geometry/Pipe Networks/Pipes/Attributes', ndims, d0, d1)
      if (rc == 0 .and. d0 > 0) n_all_cond = d0
    end if

    if (n_all_nodes <= 1 .or. n_all_cond <= 0) return

    allocate(n_name(n_all_nodes), n_sys(n_all_nodes), n_type(n_all_nodes), n_top(n_all_nodes))
    allocate(n_inv(n_all_nodes), n_area(n_all_nodes), n_ter(n_all_nodes), n_dep(n_all_nodes))
    n_all_nodes = un_h5_read_pipe_nodes(fid, n_all_nodes, n_name, n_sys, n_type, n_top, n_inv, n_area, n_ter, n_dep)

    allocate(c_name(n_all_cond), c_sys(n_all_cond), c_us(n_all_cond), c_ds(n_all_cond), c_shp(n_all_cond))
    allocate(c_len(n_all_cond), c_ris(n_all_cond), c_spn(n_all_cond), c_man(n_all_cond))
    allocate(c_z1(n_all_cond), c_z2(n_all_cond), c_ke(n_all_cond), c_kx(n_all_cond))
    allocate(c_us_off(n_all_cond), c_ds_off(n_all_cond), c_flap(n_all_cond))
    n_all_cond = un_h5_read_pipe_conduits(fid, n_all_cond, c_name, c_sys, c_us, c_ds, c_shp, &
        c_len, c_ris, c_spn, c_man, c_z1, c_z2, c_ke, c_kx)
    c_us_off = 0.0d0; c_ds_off = 0.0d0; c_flap = 0
    rc = un_h5_read_pipe_conduit_flags(fid, n_all_cond, c_us_off, c_ds_off, c_flap)

    if (n_all_nodes <= 1 .or. n_all_cond <= 0) then
      deallocate(n_name, n_sys, n_type, n_top, n_inv, n_area, n_ter, n_dep)
      deallocate(c_name, c_sys, c_us, c_ds, c_shp, c_len, c_ris, c_spn, c_man, c_z1, c_z2, c_ke, c_kx, c_us_off, c_ds_off, c_flap)
      return
    end if

    ! Optional fallback precipitation BC (when no 2D mesh captured into p2d_inlet_q)
    precip_idx = 0
    do i = 1, nbc
      if (bcs(i)%kind == BC_PRECIP .and. bcs(i)%n_pts > 0) then
        precip_idx = i
        exit
      end if
    end do

    ! Optional Pump Stations connected to Pipe Nodes
    n_ps_c = 0; n_ppts_c = 0; ps_inlet64 = ' '; ps_out64 = ' '
    ps_on = 1.0d9; ps_off = 1.0d9; ps_cstart = 0; ps_ccnt = 0; ps_chead = 0.0; ps_cflow = 0.0
    ps_startup = 0.0d0; ps_shutdown = 0.0d0; ps_out_cell = 0
    rc = un_h5_read_pipe_pump_stations(fid, int(MAX_PS, c_int32_t), int(MAX_PPTS, c_int32_t), n_ps_c, &
         ps_inlet64, ps_out64, ps_on, ps_off, ps_cstart, ps_ccnt, n_ppts_c, ps_chead, ps_cflow)
    n_ps = max(0, int(n_ps_c))
    if (n_ps > 0) rc = un_h5_read_pipe_pump_extras(fid, int(MAX_PS, c_int32_t), ps_startup, ps_shutdown, ps_out_cell)

    allocate(sys_names(n_nets), active(n_nets))
    allocate(junc_ptr(n_nets + 1), pipe_ptr(n_nets + 1), node_map(n_all_nodes))

    junc_ptr(1) = 1
    pipe_ptr(1) = 1
    do k = 1, n_nets
      sys_names(k) = trim(adjustl(net_names64(k)))
      nj = 0
      do j = 1, n_all_nodes
        s1 = trim(adjustl(n_sys(j)))
        if (s1 == sys_names(k) .or. (n_nets == 1 .and. len_trim(s1) == 0)) nj = nj + 1
      end do
      junc_ptr(k + 1) = junc_ptr(k) + nj

      np = 0
      do i = 1, n_all_cond
        s1 = trim(adjustl(c_sys(i)))
        if (s1 == sys_names(k) .or. (n_nets == 1 .and. len_trim(s1) == 0)) np = np + 1
      end do
      pipe_ptr(k + 1) = pipe_ptr(k) + np
    end do

    nj = junc_ptr(n_nets + 1) - 1
    np = pipe_ptr(n_nets + 1) - 1
    if (nj <= 1 .or. np <= 0) then
      deallocate(sys_names, active, junc_ptr, pipe_ptr, node_map)
      deallocate(n_name, n_sys, n_type, n_top, n_inv, n_area, n_ter, n_dep)
      deallocate(c_name, c_sys, c_us, c_ds, c_shp, c_len, c_ris, c_spn, c_man, c_z1, c_z2, c_ke, c_kx, c_us_off, c_ds_off, c_flap)
      return
    end if

    allocate(j_area(nj), j_qlat(nj), j_wse(nj), j_wse_old(nj), j_inv(nj), j_cmin(nj), j_ter(nj), j_catch(nj), j_inl(nj), out_deg(nj), j_orig(nj))
    allocate(p_j1(np), p_j2(np), p_len(np), p_ris(np), p_spn(np), p_wslot(np), p_afull(np))
    allocate(p_z1(np), p_z2(np), p_kloss(np), p_mann(np), p_q(np), p_q_old(np), p_q_us(np), p_is_circ(np), p_has_flap(np))
    allocate(p_nseg(np), p_h_off(np), p_q_off(np))
    allocate(mesh(n_nets), node_cell(nj), pipe_map(n_all_cond), first_cell(np), first_face(np))
    node_cell = 0
    first_cell = 0
    first_face = 0
    allocate(ps_node(max(1, n_ps)), ps_net(max(1, n_ps)), ps_z_ds(max(1, n_ps)), ps_running(max(1, n_ps)), ps_frac(max(1, n_ps)))
    allocate(ps_out_vol(max(1, n_ps)), ps_out_surf(max(1, n_ps)), ps_fa_dlr(max(1, n_ps)))
    allocate(ps_ve_n(max(1, n_ps)), ps_fa_n(max(1, n_ps)))
    allocate(ps_ve_z(MAX_PS_TAB, max(1, n_ps)), ps_ve_v(MAX_PS_TAB, max(1, n_ps)))
    allocate(ps_fa_z(MAX_PS_TAB, max(1, n_ps)), ps_fa_a(MAX_PS_TAB, max(1, n_ps)), &
             ps_fa_wp(MAX_PS_TAB, max(1, n_ps)), ps_fa_nm(MAX_PS_TAB, max(1, n_ps)))

    j_qlat = 0.0d0; j_catch = 0.0d0; j_inl = 0.0d0; out_deg = 0
    p_q = 0.0d0; p_q_old = 0.0d0; p_q_us = 0.0d0
    p_nseg = 1; p_h_off = 0; p_q_off = 0
    ps_node = 0; ps_net = 0; ps_z_ds = 0.0d0; ps_running = .false.; ps_frac = 0.0d0
    ps_out_vol = 0.0d0; ps_out_surf = 1.0d4; ps_fa_dlr = 0.0d0
    ps_ve_n = 0; ps_fa_n = 0; ps_ve_z = 0.0d0; ps_ve_v = 0.0d0
    ps_fa_z = 0.0d0; ps_fa_a = 0.0d0; ps_fa_wp = 1.0d0; ps_fa_nm = 0.04d0

    do k = 1, n_nets
      active(k) = .false.
      pipe_map = 0
      node_map = 0
      nj = 0
      do j = 1, n_all_nodes
        s1 = trim(adjustl(n_sys(j)))
        if (s1 == sys_names(k) .or. (n_nets == 1 .and. len_trim(s1) == 0)) then
          nj = nj + 1
          i = junc_ptr(k) + nj - 1
          node_map(j) = nj
          j_orig(i) = j
          j_inv(i)  = dble(n_inv(j))
          j_cmin(i) = j_inv(i)
          j_ter(i)  = merge(j_inv(i) + max(1.0d0, dble(n_dep(j))), dble(n_ter(j)), n_ter(j) /= n_ter(j))
          j_area(i) = max(1.0d0, dble(n_area(j)))
          j_wse(i)  = j_inv(i)
          j_wse_old(i) = j_wse(i)
          has_top_inlet = (len_trim(n_top(j)) > 0)
          if (has_top_inlet .or. trim(adjustl(n_type(j))) == 'Start') then
            catch_area = merge(25000.0d0, 2500.0d0, .not. params%is_si)
            j_catch(i) = max(catch_area, 500.0d0 * dble(n_area(j)))
          end if

          ! Match pump station inlet node name (format 'Davis [O13-SDS03]' or 'O13-SDS03')
          do ip = 1, n_ps
            s_ps_n = adjustl(ps_inlet64(ip))
            b_pos = index(s_ps_n, '[')
            if (b_pos > 0) then
              s_ps_n = s_ps_n(b_pos + 1:)
              b_pos = index(s_ps_n, ']')
              if (b_pos > 0) s_ps_n = s_ps_n(:b_pos - 1)
            end if
            if (trim(adjustl(s_ps_n)) == trim(adjustl(n_name(j)))) then
              ps_node(ip) = nj
              ps_net(ip) = k
            end if
          end do
        end if
      end do

      ! Read true pipe node cell minimum elevations from HEC-RAS 7.0.2 pipe mesh (node cells extend partway down sloping outgoing pipes)
      p_out_base = 'Geometry/Pipe Networks/'//trim(sys_names(k))//'/Cells Minimum Elevations'
      if (h5_path_exists(fid, trim(p_out_base)) .and. &
          h5_path_exists(fid, 'Geometry/Pipe Networks/'//trim(sys_names(k))//'/Cells Node and Conduit IDs')) then
        rc = h5_dims(fid, trim(p_out_base), ndims, d0, d1)
        if (rc == 0 .and. d0 > 0) then
          n_pcells = d0
          allocate(pcell_minz(n_pcells), pcell_ncid(2, n_pcells))
          rc = h5_read_f32(fid, trim(p_out_base), pcell_minz, n_pcells)
          if (rc > 0) rc = h5_read_i32(fid, 'Geometry/Pipe Networks/'//trim(sys_names(k))//'/Cells Node and Conduit IDs', &
                                       pcell_ncid, 2 * n_pcells)
          if (rc > 0) then
            do ic_p = 1, n_pcells
              if (pcell_ncid(2, ic_p) == -1) then
                u1 = pcell_ncid(1, ic_p) + 1
                if (u1 >= 1 .and. u1 <= n_all_nodes) then
                  if (node_map(u1) > 0 .and. pcell_minz(ic_p) == pcell_minz(ic_p)) then
                    i = junc_ptr(k) + node_map(u1) - 1
                    j_cmin(i) = min(j_inv(i), dble(pcell_minz(ic_p)))
                  end if
                end if
              end if
            end do
          end if
          deallocate(pcell_minz, pcell_ncid)
        end if
      end if

      np = 0
      do i = 1, n_all_cond
        s1 = trim(adjustl(c_sys(i)))
        if (s1 == sys_names(k) .or. (n_nets == 1 .and. len_trim(s1) == 0)) then
          u1 = 0; u2 = 0
          s1 = trim(adjustl(c_us(i)))
          s2 = trim(adjustl(c_ds(i)))
          do j = 1, n_all_nodes
            if (node_map(j) > 0) then
              if (trim(adjustl(n_name(j))) == s1) u1 = node_map(j)
              if (trim(adjustl(n_name(j))) == s2) u2 = node_map(j)
            end if
          end do
          if (u1 <= 0 .or. u2 <= 0 .or. u1 == u2) then
            u1 = max(1, min(nj, np + 1))
            u2 = max(1, min(nj, np + 2))
          end if
          np = np + 1
          j = pipe_ptr(k) + np - 1
          pipe_map(i) = j
          p_j1(j) = u1
          p_j2(j) = u2
          out_deg(junc_ptr(k) + u1 - 1) = out_deg(junc_ptr(k) + u1 - 1) + 1
          p_len(j) = max(1.0d0, dble(c_len(i)))
          p_ris(j) = max(0.25d0, dble(c_ris(i)))
          p_spn(j) = max(0.25d0, dble(c_spn(i)))
          is_c = (trim(adjustl(c_shp(i))) == 'Circular' .or. trim(adjustl(c_shp(i))) == 'Pipe')
          p_is_circ(j) = is_c
          p_has_flap(j) = (c_flap(i) /= 0)
          if (is_c) then
            p_afull(j) = max(0.05d0, 0.25d0 * PI * p_ris(j) * p_spn(j))
          else
            p_afull(j) = max(0.05d0, p_ris(j) * p_spn(j))
          end if
          p_wslot(j) = max(0.01d0, 0.015d0 * p_spn(j))
          p_z1(j) = dble(c_z1(i))
          p_z2(j) = dble(c_z2(i))
          if (abs(p_z1(j) - j_inv(junc_ptr(k) + u1 - 1)) <= 0.05d0) p_z1(j) = j_cmin(junc_ptr(k) + u1 - 1)
          if (abs(p_z2(j) - j_inv(junc_ptr(k) + u2 - 1)) <= 0.05d0) p_z2(j) = j_cmin(junc_ptr(k) + u2 - 1)
          p_kloss(j) = max(0.0d0, dble(c_ke(i)) + dble(c_kx(i)))
          p_mann(j) = max(0.005d0, dble(c_man(i)))
        end if
      end do

      call load_diffusion_network(fid, sys_names(k), k, n_nets, mesh(k), node_map, pipe_map, &
           node_cell(junc_ptr(k):junc_ptr(k+1)-1), first_cell, first_face, p_nseg)

      ! Open free-outfall sink ONLY if node has no outgoing conduits AND no pump draining it
      do i = junc_ptr(k), junc_ptr(k + 1) - 1
        if (out_deg(i) == 0) then
          is_c = .false.
          do ip = 1, n_ps
            if (ps_net(ip) == k .and. (junc_ptr(k) + ps_node(ip) - 1) == i) is_c = .true.
          end do
          if (.not. is_c) then
            j_area(i) = max(j_area(i), 1.0d5)
            node_cell(i) = 0
          end if
        end if
      end do

      if ((junc_ptr(k + 1) - junc_ptr(k)) > 1 .and. (pipe_ptr(k + 1) - pipe_ptr(k)) > 0) then
        active(k) = .true.
      end if
    end do

    ! Initialize pump outlet elevation & optional 1-cell 2D outlet subgrid storage + drainage face
    do ip = 1, n_ps
      ps_z_ds(ip) = 0.0d0
      s_ps_n = adjustl(ps_out64(ip))
      if (len_trim(s_ps_n) > 0) then
        p_out_base = 'Geometry/2D Flow Areas/'//trim(s_ps_n)//'/Cells Minimum Elevation'
        if (h5_path_exists(fid, trim(p_out_base))) then
          rc = h5_dims(fid, trim(p_out_base), ndims, d0, d1)
          if (rc == 0 .and. d0 > 0) then
            allocate(ds_minz(d0))
            rc = h5_read_f32(fid, trim(p_out_base), ds_minz, d0)
            if (rc > 0) then
              oc_nr = 0
              do oc_k = 1, d0
                if (ds_minz(oc_k) == ds_minz(oc_k)) oc_nr = oc_k
              end do
              oc_idx = int(ps_out_cell(ip))
              if (oc_idx >= 1 .and. oc_idx <= d0) then
                ps_z_ds(ip) = dble(ds_minz(oc_idx))
                ! Load outlet cell subgrid V-E table & surface area
                rc = h5_dims(fid, 'Geometry/2D Flow Areas/'//trim(s_ps_n)//'/Cells Surface Area', ndims, d0, d1)
                if (rc == 0 .and. d0 >= oc_idx) then
                  allocate(ds_surf(d0))
                  if (h5_read_f32(fid, 'Geometry/2D Flow Areas/'//trim(s_ps_n)//'/Cells Surface Area', ds_surf, d0) > 0) then
                    if (ds_surf(oc_idx) > 0.0_c_float) ps_out_surf(ip) = dble(ds_surf(oc_idx))
                  end if
                  deallocate(ds_surf)
                end if
                rc = h5_dims(fid, 'Geometry/2D Flow Areas/'//trim(s_ps_n)//'/Cells Volume Elevation Info', ndims, d0, d1)
                if (rc == 0 .and. d0 >= oc_idx .and. d1 >= 2) then
                  allocate(ds_ve_i(d1, d0))
                  if (h5_read_i32(fid, 'Geometry/2D Flow Areas/'//trim(s_ps_n)//'/Cells Volume Elevation Info', ds_ve_i, d0*d1) > 0) then
                    oc_i0 = int(ds_ve_i(1, oc_idx)) + 1
                    oc_np = int(ds_ve_i(2, oc_idx))
                    rc = h5_dims(fid, 'Geometry/2D Flow Areas/'//trim(s_ps_n)//'/Cells Volume Elevation Values', ndims, d0, d1)
                    if (rc == 0 .and. oc_np >= 2 .and. d1 >= 2 .and. oc_i0 >= 1 .and. oc_i0 + oc_np - 1 <= d0) then
                      allocate(ds_ve_v(d1, d0))
                      if (h5_read_f32(fid, 'Geometry/2D Flow Areas/'//trim(s_ps_n)//'/Cells Volume Elevation Values', ds_ve_v, d0*d1) > 0) then
                        oc_np = min(MAX_PS_TAB, oc_np)
                        ps_ve_n(ip) = oc_np
                        do oc_k = 1, oc_np
                          ps_ve_z(oc_k, ip) = dble(ds_ve_v(1, oc_i0 + oc_k - 1))
                          ps_ve_v(oc_k, ip) = dble(ds_ve_v(2, oc_i0 + oc_k - 1))
                        end do
                      end if
                      deallocate(ds_ve_v)
                    end if
                  end if
                  deallocate(ds_ve_i)
                end if
                ! Load lowest internal neighbor face of outlet cell for Manning drainage
                rc = h5_dims(fid, 'Geometry/2D Flow Areas/'//trim(s_ps_n)//'/Faces Cell Indexes', ndims, d0, d1)
                if (rc == 0 .and. d0 > 0 .and. d1 == 2 .and. oc_nr > 0) then
                  oc_nf = d0
                  allocate(ds_fc(2, oc_nf))
                  if (h5_read_i32(fid, 'Geometry/2D Flow Areas/'//trim(s_ps_n)//'/Faces Cell Indexes', ds_fc, 2*oc_nf) > 0) then
                    rc = h5_dims(fid, 'Geometry/2D Flow Areas/'//trim(s_ps_n)//'/Faces Area Elevation Info', ndims, d0, d1)
                    if (rc == 0 .and. d0 == oc_nf .and. d1 >= 2) then
                      allocate(ds_fa_i(d1, oc_nf))
                      if (h5_read_i32(fid, 'Geometry/2D Flow Areas/'//trim(s_ps_n)//'/Faces Area Elevation Info', ds_fa_i, oc_nf*d1) > 0) then
                        rc = h5_dims(fid, 'Geometry/2D Flow Areas/'//trim(s_ps_n)//'/Faces Area Elevation Values', ndims, d0, d1)
                        if (rc == 0 .and. d0 > 0 .and. d1 >= 4) then
                          allocate(ds_fa_v(d1, d0))
                          if (h5_read_f32(fid, 'Geometry/2D Flow Areas/'//trim(s_ps_n)//'/Faces Area Elevation Values', ds_fa_v, d0*d1) > 0) then
                            oc_best_f = 0; oc_best_z = 1.0d30
                            do oc_f = 1, oc_nf
                              oc_cL = int(ds_fc(1, oc_f)) + 1; oc_cR = int(ds_fc(2, oc_f)) + 1
                              if (oc_cL >= 1 .and. oc_cL <= oc_nr .and. oc_cR >= 1 .and. oc_cR <= oc_nr) then
                                if (oc_cL == oc_idx .or. oc_cR == oc_idx) then
                                  oc_i0 = int(ds_fa_i(1, oc_f)) + 1
                                  oc_np = int(ds_fa_i(2, oc_f))
                                  if (oc_np >= 2 .and. oc_i0 >= 1 .and. oc_i0 + oc_np - 1 <= d0) then
                                    if (dble(ds_fa_v(1, oc_i0)) < oc_best_z) then
                                      oc_best_z = dble(ds_fa_v(1, oc_i0))
                                      oc_best_f = oc_f
                                    end if
                                  end if
                                end if
                              end if
                            end do
                            if (oc_best_f > 0) then
                              oc_i0 = int(ds_fa_i(1, oc_best_f)) + 1
                              oc_np = min(MAX_PS_TAB, int(ds_fa_i(2, oc_best_f)))
                              ps_fa_n(ip) = oc_np
                              do oc_k = 1, oc_np
                                ps_fa_z(oc_k, ip)  = dble(ds_fa_v(1, oc_i0 + oc_k - 1))
                                ps_fa_a(oc_k, ip)  = dble(ds_fa_v(2, oc_i0 + oc_k - 1))
                                ps_fa_wp(oc_k, ip) = dble(ds_fa_v(3, oc_i0 + oc_k - 1))
                                ps_fa_nm(oc_k, ip) = dble(ds_fa_v(4, oc_i0 + oc_k - 1))
                              end do
                              oc_cL = int(ds_fc(1, oc_best_f)) + 1; oc_cR = int(ds_fc(2, oc_best_f)) + 1
                              ps_fa_dlr(ip) = sqrt(max(1.0d0, ps_out_surf(ip)))
                              rc = h5_dims(fid, 'Geometry/2D Flow Areas/'//trim(s_ps_n)//'/Cells Center Coordinate', ndims, d0, d1)
                              if (rc == 0 .and. d0 >= max(oc_cL, oc_cR) .and. d1 == 2) then
                                allocate(ds_cxy(2, d0))
                                if (h5_read_f64(fid, 'Geometry/2D Flow Areas/'//trim(s_ps_n)//'/Cells Center Coordinate', ds_cxy, 2*d0) > 0) then
                                  oc_d_lr = hypot(ds_cxy(1, oc_cR) - ds_cxy(1, oc_cL), ds_cxy(2, oc_cR) - ds_cxy(2, oc_cL))
                                  if (oc_d_lr > 1.0d0) ps_fa_dlr(ip) = oc_d_lr
                                end if
                                deallocate(ds_cxy)
                              end if
                            end if
                          end if
                          deallocate(ds_fa_v)
                        end if
                      end if
                      deallocate(ds_fa_i)
                    end if
                  end if
                  deallocate(ds_fc)
                end if
              else
                ps_z_ds(ip) = dble(minval(ds_minz)) + 1.0d0
              end if
            end if
            deallocate(ds_minz)
          end if
        end if
      end if
      if (ps_z_ds(ip) == 0.0d0 .and. ps_net(ip) > 0 .and. ps_node(ip) > 0) then
        i = junc_ptr(ps_net(ip)) + ps_node(ip) - 1
        ps_z_ds(ip) = j_ter(i) - 5.0d0
      end if
    end do

    if (p2d_active .and. p2d_dt > 0.0d0 .and. p2d_n_steps > 0) then
      dt = p2d_dt
      n_steps = p2d_n_steps
    else
      dt = max(1.0d0, min(60.0d0, params%dt_sec))
      n_steps = max(1, nint(params%total_sec / dt))
    end if
    if (p2d_active .and. p2d_output_dt > 0.d0) then
      ! Pipe and surface datasets share the same HDF time axis.
      call output_grid(params%total_sec, p2d_output_dt, p2d_dt, duration, output_interval, out_stride, n_steps, n_out)
    else
      out_stride = max(1, nint(max(dt, params%out_dt_sec) / dt))
      n_out = 1 + (n_steps / out_stride)
      if (n_out < 2) then
        out_stride = max(1, n_steps / max(1, min(100, n_steps) - 1))
        n_out = 1 + (n_steps / out_stride)
      end if
    end if

    nj = junc_ptr(n_nets + 1) - 1
    np = pipe_ptr(n_nets + 1) - 1
    ! Subdivide long conduits into finite-volume sub-cells (eliminated exactly via O(M) tridiagonal Schur complement)
    dx_target = merge(30.0d0, 80.0d0, params%is_si)
    tot_sh = 0; tot_sq = 0
    do j = 1, np
      if (first_face(j) == 0) p_nseg(j) = max(1, min(max_analytical_segments, ceiling(p_len(j)/dx_target)))
      m_seg = p_nseg(j)
      p_h_off(j) = tot_sh
      p_q_off(j) = tot_sq
      tot_sh = tot_sh + max(0, m_seg - 1)
      tot_sq = tot_sq + m_seg
    end do
    allocate(sub_h(max(1, tot_sh)), sub_h_old(max(1, tot_sh)), sub_z(max(1, tot_sh)), sub_v_old(max(1, tot_sh)))
    allocate(sub_xr(max(1, tot_sh)), sub_xu(max(1, tot_sh)), sub_xv(max(1, tot_sh)))
    allocate(sub_q(max(1, tot_sq)), sub_q_old(max(1, tot_sq)), diffusion_cf(tot_sq))
    max_segments = maxval(p_nseg)
    allocate(loc_h(0:max_segments), loc_z(0:max_segments), loc_q(max_segments), loc_c(max_segments))
    allocate(loc_v(max_segments), loc_s(max_segments), loc_diag(max_segments), loc_rr(max_segments))
    allocate(loc_xr(max_segments), loc_xu(max_segments), loc_xv(max_segments))
    sub_h = 0.0d0; sub_h_old = 0.0d0; sub_z = 0.0d0; sub_v_old = 0.0d0
    sub_xr = 0.0d0; sub_xu = 0.0d0; sub_xv = 0.0d0
    sub_q = 0.0d0; sub_q_old = 0.0d0
    do k = 1, n_nets
      do j = pipe_ptr(k), pipe_ptr(k+1)-1
        m_seg = p_nseg(j)
        do m_idx = 1, m_seg-1
          cell = p_h_off(j)+m_idx
          if (first_cell(j) > 0) then
            sub_z(cell) = mesh(k)%cells%elevation(first_cell(j)+m_idx-1)
          else
            sub_z(cell) = p_z1(j) + (dble(m_idx)/dble(m_seg))*(p_z2(j)-p_z1(j))
          end if
        end do
      end do
    end do
    sub_h = sub_z
    sub_h_old = sub_z

    allocate(out_j(nj, n_out), out_inl(nj, n_out), out_q(np, n_out), out_q_us(np, n_out))
    out_j(:, 1) = real(j_wse, c_float)
    out_inl(:, 1) = 0.0_c_float
    out_q(:, 1) = real(p_q, c_float)
    out_q_us(:, 1) = real(p_q_us, c_float)
    out_idx = 1
    j_wse = j_cmin
    j_wse_old = j_cmin

    do step = 1, n_steps
      if (p2d_active .and. p2d_output_dt > 0.d0) then
        call integration_step(step, out_stride, p2d_dt, duration, output_interval, t_curr, dt)
      else
        t_curr = dble(step) * dt
      end if
      if (p2d_active .and. step <= p2d_n_steps) then
        do i = 1, size(j_inl)
          if (j_orig(i) >= 1 .and. j_orig(i) <= p2d_n_nodes) then
            j_inl(i) = p2d_inlet_q(j_orig(i), step)
          else
            j_inl(i) = 0.0d0
          end if
        end do
        j_qlat = j_inl
      else if (precip_idx > 0) then
        rain_in_hr = max(0.0d0, eval_ts(bcs(precip_idx), t_curr))
        if (params%is_si) then
          rain_fts = rain_in_hr / (1000.0d0 * 3600.0d0)
        else
          rain_fts = rain_in_hr / (12.0d0 * 3600.0d0)
        end if
        j_inl = rain_fts * j_catch
        j_qlat = j_inl
      else
        j_inl = 0.0d0
        j_qlat = 0.0d0
      end if

      do k = 1, n_nets
        if (.not. active(k)) cycle
        u1 = junc_ptr(k); nj = junc_ptr(k + 1) - u1
        u2 = pipe_ptr(k); np = pipe_ptr(k + 1) - u2
        allocate(mat(nj, nj), rhs_v(nj), dh_v(nj), s_node(nj), q_pump_n(nj), v_node_old(nj), v_node_cur(nj))

        ! Exact conservative storage volume at start of step (node shaft + end half-sub-cells + internal sub-cells)
        do i = 1, nj
          h_abv = max(0.0d0, j_wse_old(u1 + i - 1) - j_cmin(u1 + i - 1))
          cell = node_cell(u1+i-1)
          if (cell > 0) then
            call pipe_storage(mesh(k)%cells, cell, j_wse_old(u1+i-1), j_area(u1+i-1), v_node_old(i), a1_e)
          else if (j_wse_old(u1 + i - 1) > j_ter(u1 + i - 1)) then
            v_node_old(i) = j_area(u1 + i - 1) * max(0.0d0, j_ter(u1 + i - 1) - j_cmin(u1 + i - 1)) + &
                            20.0d0 * j_area(u1 + i - 1) * (j_wse_old(u1 + i - 1) - j_ter(u1 + i - 1))
          else
            v_node_old(i) = j_area(u1 + i - 1) * h_abv
          end if
        end do
        do i = 1, np
          j = u2 + i - 1
          m_seg = p_nseg(j)
          dx_s = p_len(j) / dble(m_seg)
          if (first_face(j) > 0) then
            ! Tabulated junction volumes already include the end portions of
            ! connected pipes. Freeze the face geometry at the old time.
            loc_h(0) = j_wse_old(u1+p_j1(j)-1)
            loc_h(m_seg) = j_wse_old(u1+p_j2(j)-1)
            loc_h(1:m_seg-1) = sub_h_old(p_h_off(j)+1:p_h_off(j)+m_seg-1)
            do m_idx = 1, m_seg-1
              call pipe_storage(mesh(k)%cells, first_cell(j)+m_idx-1, loc_h(m_idx), dx_s*p_wslot(j), &
                                sub_v_old(p_h_off(j)+m_idx), a1_e)
            end do
            do m_idx = 1, m_seg
              diffusion_cf(p_q_off(j)+m_idx) = pipe_conductance(mesh(k)%faces, first_face(j)+m_idx-1, &
                  loc_h(m_idx-1), loc_h(m_idx), p_spn(j), p_mann(j), phi_u, p_kloss(j)/m_seg, dx_s, g)
            end do
            cycle
          end if
          y1 = max(0.0d0, j_wse_old(u1 + p_j1(j) - 1) - p_z1(j))
          y2 = max(0.0d0, j_wse_old(u1 + p_j2(j) - 1) - p_z2(j))
          if (y1 > 0.0d0) then
            call pipe_geom_props(p_is_circ(j), p_ris(j), p_spn(j), y1, p_afull(j), p_wslot(j), phi_u, p_mann(j), a1_e, t1_e, k1_e)
            v_node_old(p_j1(j)) = v_node_old(p_j1(j)) + 0.5d0 * dx_s * a1_e
          end if
          if (y2 > 0.0d0) then
            call pipe_geom_props(p_is_circ(j), p_ris(j), p_spn(j), y2, p_afull(j), p_wslot(j), phi_u, p_mann(j), a2_e, t2_e, k2_e)
            v_node_old(p_j2(j)) = v_node_old(p_j2(j)) + 0.5d0 * dx_s * a2_e
          end if
          do m_idx = 1, m_seg - 1
            y_m = max(0.0d0, sub_h_old(p_h_off(j) + m_idx) - sub_z(p_h_off(j) + m_idx))
            if (y_m > 0.0d0) then
              call pipe_geom_props(p_is_circ(j), p_ris(j), p_spn(j), y_m, p_afull(j), p_wslot(j), phi_u, p_mann(j), a1_e, t1_e, k1_e)
              sub_v_old(p_h_off(j) + m_idx) = dx_s * a1_e
            else
              sub_v_old(p_h_off(j) + m_idx) = 0.0d0
            end if
          end do
        end do

        q_pump_n = 0.0d0
        do ip = 1, n_ps
          if (ps_net(ip) == k .and. ps_node(ip) >= 1 .and. ps_node(ip) <= nj) then
            i = u1 + ps_node(ip) - 1
            if (j_wse_old(i) >= ps_on(ip)) ps_running(ip) = .true.
            if (j_wse_old(i) <= ps_off(ip)) ps_running(ip) = .false.
            ps_frac(ip) = pump_ramp_step(ps_running(ip), ps_frac(ip), dt, ps_startup(ip), ps_shutdown(ip))
            if (ps_frac(ip) > 1.0d-9 .and. ps_ccnt(ip) > 0) then
              h_head = max(0.0d0, ps_z_ds(ip) - j_wse_old(i))
              q_p = dble(ps_cflow(ps_cstart(ip)))
              if (h_head <= dble(ps_chead(ps_cstart(ip)))) then
                q_p = dble(ps_cflow(ps_cstart(ip)))
              else if (h_head >= dble(ps_chead(ps_cstart(ip) + ps_ccnt(ip) - 1))) then
                q_p = dble(ps_cflow(ps_cstart(ip) + ps_ccnt(ip) - 1))
                if (ps_ccnt(ip) >= 2) then
                  j = ps_cstart(ip) + ps_ccnt(ip) - 1
                  z_ds_est = dble(ps_chead(j) - ps_chead(j - 1))
                  if (z_ds_est > 1.0d-6) then
                    q_p = max(0.0d0, q_p + (h_head - dble(ps_chead(j))) * &
                              dble(ps_cflow(j) - ps_cflow(j - 1)) / z_ds_est)
                  end if
                end if
              else
                do j = 1, ps_ccnt(ip) - 1
                  if (h_head >= dble(ps_chead(ps_cstart(ip) + j - 1)) .and. &
                      h_head <= dble(ps_chead(ps_cstart(ip) + j))) then
                    z_ds_est = (h_head - dble(ps_chead(ps_cstart(ip) + j - 1))) / &
                               max(1.0d-6, dble(ps_chead(ps_cstart(ip) + j) - ps_chead(ps_cstart(ip) + j - 1)))
                    q_p = (1.0d0 - z_ds_est) * dble(ps_cflow(ps_cstart(ip) + j - 1)) + &
                          z_ds_est * dble(ps_cflow(ps_cstart(ip) + j))
                    exit
                  end if
                end do
              end if
              q_p = ps_frac(ip) * q_p
              ! Include incoming conduit flow in available wet-well water volume so pump is not artificially starved
              q_base = j_qlat(i)
              do j = u2, u2 + np - 1
                if (p_j2(j) == ps_node(ip) .and. sub_q_old(p_q_off(j) + p_nseg(j)) > 0.0d0) &
                     q_base = q_base + sub_q_old(p_q_off(j) + p_nseg(j))
                if (p_j1(j) == ps_node(ip) .and. sub_q_old(p_q_off(j) + 1) < 0.0d0) &
                     q_base = q_base - sub_q_old(p_q_off(j) + 1)
              end do
              q_pump_n(ps_node(ip)) = max(0.0d0, min(q_p, max(0.0d0, (j_wse_old(i) - ps_off(ip)) * j_area(i) / dt + q_base)))
            end if
            if (ps_ve_n(ip) >= 2) then
              call step_pump_outlet_cell(ps_ve_n(ip), ps_ve_z(:, ip), ps_ve_v(:, ip), ps_out_surf(ip), &
                   ps_fa_n(ip), ps_fa_z(:, ip), ps_fa_a(:, ip), ps_fa_wp(:, ip), ps_fa_nm(:, ip), &
                   ps_fa_dlr(ip), phi_u, q_pump_n(ps_node(ip)), dt, ps_out_vol(ip), ps_z_ds(ip))
            end if
          end if
        end do

        do it = 1, 16
          mat = 0.0d0; rhs_v = 0.0d0
          do i = 1, nj
            h_abv = max(0.0d0, j_wse(u1 + i - 1) - j_cmin(u1 + i - 1))
            cell = node_cell(u1+i-1)
            if (cell > 0) then
              call pipe_storage(mesh(k)%cells, cell, j_wse(u1+i-1), j_area(u1+i-1), v_node_cur(i), s_node(i))
            else if (j_wse(u1 + i - 1) > j_ter(u1 + i - 1)) then
              s_node(i) = 20.0d0 * j_area(u1 + i - 1)
              v_node_cur(i) = j_area(u1 + i - 1) * max(0.0d0, j_ter(u1 + i - 1) - j_cmin(u1 + i - 1)) + &
                              20.0d0 * j_area(u1 + i - 1) * (j_wse(u1 + i - 1) - j_ter(u1 + i - 1))
            else
              s_node(i) = j_area(u1 + i - 1)
              v_node_cur(i) = j_area(u1 + i - 1) * h_abv
            end if
          end do

          do i = 1, np
            j = u2 + i - 1
            m_seg = p_nseg(j)
            k_int = m_seg - 1
            dx_s = p_len(j) / dble(m_seg)
            kl_s = p_kloss(j) / dble(m_seg)
            associate (iu => p_j1(j), iv => p_j2(j), h1 => j_wse(u1 + p_j1(j) - 1), h2 => j_wse(u1 + p_j2(j) - 1))
              y1 = max(0.0d0, h1 - p_z1(j))
              y2 = max(0.0d0, h2 - p_z2(j))
              if (first_face(j) == 0 .and. y1 > 0.0d0) then
                call pipe_geom_props(p_is_circ(j), p_ris(j), p_spn(j), y1, p_afull(j), p_wslot(j), phi_u, p_mann(j), a1_e, t1_e, k1_e)
                v_node_cur(iu) = v_node_cur(iu) + 0.5d0 * dx_s * a1_e
                s_node(iu) = s_node(iu) + 0.5d0 * dx_s * t1_e
              end if
              if (first_face(j) == 0 .and. y2 > 0.0d0) then
                call pipe_geom_props(p_is_circ(j), p_ris(j), p_spn(j), y2, p_afull(j), p_wslot(j), phi_u, p_mann(j), a2_e, t2_e, k2_e)
                v_node_cur(iv) = v_node_cur(iv) + 0.5d0 * dx_s * a2_e
                s_node(iv) = s_node(iv) + 0.5d0 * dx_s * t2_e
              end if

              if (k_int == 0) then
                call segment_flux(j, 1, p_z1(j), p_z2(j), h1, h2, q_e, c_e)
                mat(iu, iu) = mat(iu, iu) + c_e
                mat(iv, iv) = mat(iv, iv) + c_e
                mat(iu, iv) = mat(iu, iv) - c_e
                mat(iv, iu) = mat(iv, iu) - c_e
                rhs_v(iu) = rhs_v(iu) - q_e
                rhs_v(iv) = rhs_v(iv) + q_e
              else
                loc_h(0) = h1; loc_z(0) = p_z1(j)
                loc_h(m_seg) = h2; loc_z(m_seg) = p_z2(j)
                do m_idx = 1, k_int
                  loc_h(m_idx) = sub_h(p_h_off(j) + m_idx)
                  loc_z(m_idx) = sub_z(p_h_off(j) + m_idx)
                  y_m = max(0.0d0, loc_h(m_idx) - loc_z(m_idx))
                  if (first_cell(j) > 0) then
                    call pipe_storage(mesh(k)%cells, first_cell(j)+m_idx-1, loc_h(m_idx), dx_s*p_wslot(j), &
                                      loc_v(m_idx), loc_s(m_idx))
                  else if (y_m > 0.0d0) then
                    call pipe_geom_props(p_is_circ(j), p_ris(j), p_spn(j), y_m, p_afull(j), p_wslot(j), &
                         phi_u, p_mann(j), a1_e, t1_e, k1_e)
                    loc_v(m_idx) = dx_s * a1_e
                    loc_s(m_idx) = dx_s * t1_e
                  else
                    loc_v(m_idx) = 0.0d0
                    loc_s(m_idx) = dx_s * p_wslot(j)
                  end if
                end do
                do m_idx = 1, m_seg
                  call segment_flux(j, m_idx, loc_z(m_idx-1), loc_z(m_idx), loc_h(m_idx-1), loc_h(m_idx), &
                                    loc_q(m_idx), loc_c(m_idx))
                end do
                do m_idx = 1, k_int
                  loc_diag(m_idx) = loc_s(m_idx) / dt + loc_c(m_idx) + loc_c(m_idx + 1) + 1.0d-8
                  loc_rr(m_idx) = loc_q(m_idx) - loc_q(m_idx + 1) - &
                                  (loc_v(m_idx) - sub_v_old(p_h_off(j) + m_idx)) / dt
                end do
                call condense_pipe_tridiag(k_int, loc_diag(1:k_int), loc_c(1:m_seg), loc_rr(1:k_int), &
                     loc_c(1), loc_c(m_seg), loc_xr(1:k_int), loc_xu(1:k_int), loc_xv(1:k_int))
                do m_idx = 1, k_int
                  sub_xr(p_h_off(j) + m_idx) = loc_xr(m_idx)
                  sub_xu(p_h_off(j) + m_idx) = loc_xu(m_idx)
                  sub_xv(p_h_off(j) + m_idx) = loc_xv(m_idx)
                end do
                mat(iu, iu) = mat(iu, iu) + loc_c(1) * (1.0d0 - loc_xu(1))
                mat(iu, iv) = mat(iu, iv) - loc_c(1) * loc_xv(1)
                rhs_v(iu)   = rhs_v(iu)   - (loc_q(1) - loc_c(1) * loc_xr(1))
                mat(iv, iv) = mat(iv, iv) + loc_c(m_seg) * (1.0d0 - loc_xv(k_int))
                mat(iv, iu) = mat(iv, iu) - loc_c(m_seg) * loc_xu(k_int)
                rhs_v(iv)   = rhs_v(iv)   + (loc_q(m_seg) + loc_c(m_seg) * loc_xr(k_int))
              end if
            end associate
          end do

          do i = 1, nj
            mat(i, i) = mat(i, i) + s_node(i) / dt
            rhs_v(i) = rhs_v(i) + (j_qlat(u1 + i - 1) - q_pump_n(i)) - &
                       (v_node_cur(i) - v_node_old(i)) / dt
          end do

          call solve_dense_linear(nj, mat, rhs_v, dh_v)
          max_dh_it = 0.0d0
          do i = 1, nj
            dh_m = max(-2.0d0, min(2.0d0, dh_v(i)))
            j_wse(u1 + i - 1) = max(j_cmin(u1 + i - 1), j_wse(u1 + i - 1) + dh_m)
            max_dh_it = max(max_dh_it, abs(dh_m))
          end do
          do i = 1, np
            j = u2 + i - 1
            m_seg = p_nseg(j)
            k_int = m_seg - 1
            dx_s = p_len(j) / dble(m_seg)
            kl_s = p_kloss(j) / dble(m_seg)
            associate (iu => p_j1(j), iv => p_j2(j), h1 => j_wse(u1 + p_j1(j) - 1), h2 => j_wse(u1 + p_j2(j) - 1))
              do m_idx = 1, k_int
                dh_m = sub_xr(p_h_off(j) + m_idx) + sub_xu(p_h_off(j) + m_idx) * dh_v(iu) + &
                       sub_xv(p_h_off(j) + m_idx) * dh_v(iv)
                dh_m = max(-2.0d0, min(2.0d0, dh_m))
                sub_h(p_h_off(j) + m_idx) = max(sub_z(p_h_off(j) + m_idx), sub_h(p_h_off(j) + m_idx) + dh_m)
                max_dh_it = max(max_dh_it, abs(dh_m))
              end do
              do m_idx = 1, m_seg
                if (m_idx == 1) then
                  z_a = p_z1(j); y1 = h1
                else
                  z_a = sub_z(p_h_off(j) + m_idx - 1); y1 = sub_h(p_h_off(j) + m_idx - 1)
                end if
                if (m_idx == m_seg) then
                  z_b = p_z2(j); y2 = h2
                else
                  z_b = sub_z(p_h_off(j) + m_idx); y2 = sub_h(p_h_off(j) + m_idx)
                end if
                call segment_flux(j, m_idx, z_a, z_b, y1, y2, q_e, c_e)
                sub_q(p_q_off(j) + m_idx) = q_e
              end do
              p_q_us(j) = sub_q(p_q_off(j) + 1)
              p_q(j)    = sub_q(p_q_off(j) + m_seg)
            end associate
          end do
          if (max_dh_it < 1.0d-5) exit
        end do

        deallocate(mat, rhs_v, dh_v, s_node, q_pump_n, v_node_old, v_node_cur)
      end do

      j_wse_old = j_wse
      p_q_old = p_q
      sub_h_old = sub_h
      sub_q_old = sub_q

      if (mod(step, out_stride) == 0 .and. out_idx < n_out) then
        out_idx = out_idx + 1
        out_j(:, out_idx) = real(j_wse, c_float)
        out_inl(:, out_idx) = real(j_inl, c_float)
        out_q(:, out_idx) = real(p_q, c_float)
        out_q_us(:, out_idx) = real(p_q_us, c_float)
      end if
    end do
    do while (out_idx < n_out)
      out_idx = out_idx + 1
      out_j(:, out_idx) = real(j_wse, c_float)
      out_inl(:, out_idx) = real(j_inl, c_float)
      out_q(:, out_idx) = real(p_q, c_float)
      out_q_us(:, out_idx) = real(p_q_us, c_float)
    end do

    do k = 1, n_nets
      if (.not. active(k)) cycle
      nj = junc_ptr(k + 1) - junc_ptr(k)
      np = pipe_ptr(k + 1) - pipe_ptr(k)
      allocate(perm_n(n_all_nodes), perm_c(n_all_cond), cn_id(n_all_nodes), ca_id(n_all_nodes), cc_id(n_all_nodes))
      allocate(out_perm_j(nj, n_out), out_perm_i(nj, n_out), out_perm_q(np, n_out), out_perm_qu(np, n_out))
      n_ni = 0; n_ci = 0; n_co = 0
      rc = un_h5_read_pipe_net_map(fid, trim(sys_names(k)), int(len_trim(sys_names(k)), c_int32_t), &
           n_all_nodes, n_all_cond, n_ni, perm_n, n_ci, perm_c, n_co, cn_id, ca_id, cc_id)

      if (rc == 0 .and. n_ni == nj) then
        do i = 1, nj
          u1 = perm_n(i)
          ! Map original global node index u1 -> packed node index in net k
          out_perm_j(i, :) = out_j(junc_ptr(k), :)
          out_perm_i(i, :) = out_inl(junc_ptr(k), :)
          do j = junc_ptr(k), junc_ptr(k + 1) - 1
            if (j_orig(j) == u1) then
              out_perm_j(i, :) = out_j(j, :)
              out_perm_i(i, :) = out_inl(j, :)
              exit
            end if
          end do
        end do
      else
        out_perm_j = out_j(junc_ptr(k):junc_ptr(k + 1) - 1, :)
        out_perm_i = out_inl(junc_ptr(k):junc_ptr(k + 1) - 1, :)
      end if

      if (rc == 0 .and. n_ci == np) then
        do i = 1, np
          u2 = max(1, min(np, int(perm_c(i))))
          out_perm_q(i, :)  = out_q(pipe_ptr(k) + u2 - 1, :)
          out_perm_qu(i, :) = out_q_us(pipe_ptr(k) + u2 - 1, :)
        end do
      else
        out_perm_q  = out_q(pipe_ptr(k):pipe_ptr(k + 1) - 1, :)
        out_perm_qu = out_q_us(pipe_ptr(k):pipe_ptr(k + 1) - 1, :)
      end if

      p_out_base = 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Pipe Networks/'//trim(sys_names(k))
      rc = h5_ensure_grp(fid, trim(p_out_base)//'/Nodes')
      rc = h5_ensure_grp(fid, trim(p_out_base)//'/Pipes')
      rc = h5_ensure_grp(fid, trim(p_out_base)//'/Conduits')
      rc = h5_write_f32_2d(fid, trim(p_out_base)//'/Nodes/Water Surface', n_out, nj, out_perm_j)
      rc = h5_write_f32_2d(fid, trim(p_out_base)//'/Nodes/Top + Side Inlet Flow', n_out, nj, out_perm_i)
      rc = h5_write_f32_2d(fid, trim(p_out_base)//'/Pipes/Pipe Flow DS', n_out, np, out_perm_q)
      rc = h5_write_f32_2d(fid, trim(p_out_base)//'/Pipes/Pipe Flow US', n_out, np, out_perm_qu)
      rc = h5_write_f32_2d(fid, trim(p_out_base)//'/Conduits/Flow', n_out, np, out_perm_q)
      deallocate(perm_n, perm_c, cn_id, ca_id, cc_id, out_perm_j, out_perm_i, out_perm_q, out_perm_qu)
    end do

    deallocate(out_j, out_inl, out_q, out_q_us, j_area, j_qlat, j_wse, j_wse_old, j_inv, j_cmin, j_ter, j_catch, j_inl, out_deg, j_orig)
    deallocate(p_j1, p_j2, p_len, p_ris, p_spn, p_wslot, p_afull, p_z1, p_z2, p_kloss, p_mann, p_q, p_q_old, p_q_us, p_is_circ, p_has_flap)
    deallocate(p_nseg, p_h_off, p_q_off, sub_h, sub_h_old, sub_z, sub_v_old, sub_q, sub_q_old, sub_xr, sub_xu, sub_xv)
    deallocate(ps_node, ps_net, ps_z_ds, ps_running, ps_frac, ps_out_vol, ps_out_surf, ps_fa_dlr, &
               ps_ve_n, ps_fa_n, ps_ve_z, ps_ve_v, ps_fa_z, ps_fa_a, ps_fa_wp, ps_fa_nm)
    deallocate(sys_names, active, junc_ptr, pipe_ptr, node_map)
    deallocate(n_name, n_sys, n_type, n_top, n_inv, n_area, n_ter, n_dep)
    deallocate(c_name, c_sys, c_us, c_ds, c_shp, c_len, c_ris, c_spn, c_man, c_z1, c_z2, c_ke, c_kx, c_us_off, c_ds_off, c_flap)
    call clear_pipe_2d_coupling()

  contains
    subroutine segment_flux(pipe, segment, z1, z2, h1, h2, flow, derivative)
      integer, intent(in) :: pipe, segment
      real(real64), intent(in) :: z1, z2, h1, h2
      real(real64), intent(out) :: flow, derivative
      integer :: face
      face = p_q_off(pipe)+segment
      if (first_face(pipe) == 0) then
        call pipe_segment_flux(p_is_circ(pipe), p_ris(pipe), p_spn(pipe), p_afull(pipe), p_wslot(pipe), &
             phi_u, p_mann(pipe), kl_s, dx_s, g, dt, p_has_flap(pipe), z1, z2, h1, h2, sub_q_old(face), flow, derivative)
      else
        derivative = diffusion_cf(face)
        if (p_has_flap(pipe) .and. h1 < h2) derivative = 0.d0
        flow = derivative*(h1-h2)
      end if
    end subroutine segment_flux
  end subroutine run_pipe_networks_if_present

end module pipes_lava_driver
