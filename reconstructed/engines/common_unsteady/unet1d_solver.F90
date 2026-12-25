module unet1d_solver
  use iso_c_binding
  use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
  use iso_fortran_env, only: real64, real32, int32
  use unsteady_hdf5_mod
  use bfile_parser
#ifdef RAS_WITH_SEDIMENT
  use sed_unsteady_io, only: sed_sim_cfg_t
  use sed_1d_unsteady
#endif
  implicit none

  type :: xs_geom_t
    character(len=16) :: river = ' '
    character(len=16) :: reach = ' '
    character(len=8)  :: rs = ' '
    character(len=16) :: name = ' '
    real(real64) :: len_lob = 0.0d0
    real(real64) :: len_ch  = 100.0d0
    real(real64) :: len_rob = 0.0d0
    real(real64) :: len_ob  = 100.0d0
    real(real64) :: contr = 0.1d0
    real(real64) :: expan = 0.3d0
    integer :: i_start = 1
    integer :: n_pts = 0
    real(real64) :: z_min = 0.0d0
    real(real64) :: z_max = 100.0d0
    real(real64) :: z_init = 1.0d0
#ifdef RAS_WITH_SEDIMENT
    real(real64) :: z_bed_shift = 0.0d0
#endif
    integer :: reach_id = 1
  end type xs_geom_t

  type :: sa_geom_t
    character(len=16) :: name = ' '
    character(len=16) :: mode = ' '
    real(real64) :: avg_area = 0.0d0
    real(real64) :: min_elev = 0.0d0
    real(real64) :: vol_scale = 43560.0d0
    integer :: v_start = 1
    integer :: n_pts = 0
    real(real64) :: z_curr = 0.0d0
    real(real64) :: z_prev = 0.0d0
  end type sa_geom_t

  type :: struct_conn_t
    integer :: kind = 0         ! 1=inline weir, 2=lateral weir XS->SA, 3=SA-to-SA, 4=culvert, 5=bridge
    integer :: xs_us = 0
    integer :: xs_ds = 0
    integer :: xs_end = 0       ! last river cell spanned by a multi-cell lateral structure
    integer :: sa_idx = 0       ! >0 if connected to SA (kind=2)
    integer :: sa_us = 0        ! kind=3 US SA
    integer :: sa_ds = 0        ! kind=3 DS SA
    real(real64) :: weir_coef = 2.6d0
    real(real64) :: weir_elev = 0.0d0
    real(real64) :: weir_len = 10.0d0
    real(real64) :: q_curr = 0.0d0
    logical :: is_ogee = .false.
    real(real64) :: ogee_hd = 0.0d0
    real(real64) :: ogee_p = 0.0d0
    integer :: culv_shape = 0   ! 1=Circular, 2=Box
    integer :: culv_nbar = 0
    real(real64) :: culv_rise = 0.0d0
    real(real64) :: culv_span = 0.0d0
    real(real64) :: culv_len = 30.0d0
    real(real64) :: culv_mann = 0.025d0
    real(real64) :: culv_ke = 0.5d0
    real(real64) :: culv_kx = 1.0d0
    real(real64) :: culv_z_us = 0.0d0
    real(real64) :: culv_z_ds = 0.0d0
    real(real64) :: br_bed_z = 0.0d0
    real(real64) :: br_low_chord = 0.0d0
    real(real64) :: br_width = 0.0d0
    real(real64) :: br_area = 0.0d0
    real(real64) :: br_cd = 0.8d0
    integer :: flap_gates = 0
    real(real64) :: hw_dist = 0.0d0
    real(real64) :: cell_len = 0.0d0
    integer :: prof_start = 1
    integer :: prof_cnt = 0
    real(real64) :: prof_min_z = -1.0d30
    logical :: has_pt = .false.
    integer :: pt_nc = 0
    integer, allocatable :: pt_idx(:), pt_cnt(:)
    real(real64), allocatable :: pt_q(:), pt_hw(:)
    integer :: outlet_bc_idx = 0
    integer :: outlet_rc_idx = 0
#ifdef RAS_WITH_SEDIMENT
    logical :: has_lateral_gate = .false.
    real(real64) :: lowest_invert = huge(1.0d0)
#endif
  end type struct_conn_t

  type :: culv_grp_t
    integer :: str_idx = 0
    integer :: shape = 1
    integer :: nbar = 0
    integer :: flap_gates = 0
    real(real64) :: rise = 0.0d0
    real(real64) :: span = 0.0d0
    real(real64) :: len = 30.0d0
    real(real64) :: mann = 0.025d0
    real(real64) :: ke = 0.5d0
    real(real64) :: kx = 1.0d0
    real(real64) :: z_us = 0.0d0
    real(real64) :: z_ds = 0.0d0
    real(real64) :: sta = -1.0d0
  end type culv_grp_t

  type :: gate_grp_t
    integer :: str_idx = 0
    character(len=32) :: name = ' '
    integer :: openings = 1
    integer :: method = 1
    real(real64) :: width = 10.0d0
    real(real64) :: height = 10.0d0
    real(real64) :: invert = 0.0d0
    real(real64) :: sluice_cd = 0.68d0
    real(real64) :: radial_cd = 0.68d0
    real(real64) :: orif_cd = 0.80d0
    real(real64) :: weir_cd = 3.10d0
    logical :: ogee_sill = .false.
    real(real64) :: sill_design_head = 0.0d0
    real(real64) :: open_exp = 1.0d0
    real(real64) :: head_exp = 0.5d0
    real(real64), allocatable :: centers(:)
    integer :: bc_idx = 0
    logical :: use_ctrl_open = .false.
    integer :: head_reference = -1
    logical :: sill_head = .false.
    real(real64) :: ctrl_open = 0.0d0
  end type gate_grp_t

  ! A control decision can require many routing steps of gate travel.
  type :: overflow_motion_t
    real(real64) :: limit = 0.0d0
    real(real64) :: requested = 0.0d0
    real(real64) :: discharge = 0.0d0
  end type overflow_motion_t

  type :: reach_end_t
    integer :: junc_id = 0      ! 0=external BC, >0 internal junction id, <0 = -sa_idx
    logical :: is_junc_anchor = .false.
  end type reach_end_t

contains

  subroutine interp_htab(xs, xval, z_in, area, conv, topw, a_ch, beta, alpha)
    type(xs_geom_t), intent(in) :: xs
    real(real64), intent(in) :: xval(:, :)
    real(real64), intent(in) :: z_in
    real(real64), intent(out) :: area, conv, topw, a_ch, beta
    real(real64), intent(out), optional :: alpha
    integer :: i0, np, lo, hi, mid
    real(real64) :: z, z0, z1, w, dz_ext, k0, k1

#ifdef RAS_WITH_SEDIMENT
    z = z_in - xs%z_bed_shift
#else
    z = z_in
#endif

    i0 = xs%i_start
    np = xs%n_pts
    if (present(alpha)) alpha = 1.0d0
    if (np <= 0) then
      area = 10.0d0; conv = 1000.0d0; topw = 10.0d0; a_ch = 10.0d0; beta = 1.0d0
      return
    end if
    z0 = xval(1, i0)
    z1 = xval(1, i0 + np - 1)

    if (z <= z0) then
      dz_ext = max(0.05d0, 0.05d0 + 0.02d0 * (z0 - z))
      topw = max(0.5d0, xval(17, i0 + min(1, np-1)) * 0.05d0)
      area = max(0.05d0, topw * dz_ext)
      a_ch = area
      conv = max(0.5d0, (xval(8, i0 + min(1, np-1)) + xval(9, i0 + min(1, np-1)) + &
             xval(10, i0 + min(1, np-1))) * 0.02d0)
      beta = 1.0d0
      return
    end if

    if (z >= z1) then
      dz_ext = z - z1
      topw = max(1.0d0, xval(17, i0 + np - 1))
      area = xval(2, i0 + np - 1) + xval(3, i0 + np - 1) + xval(4, i0 + np - 1) + topw * dz_ext
      a_ch = xval(3, i0 + np - 1) + topw * dz_ext * 0.5d0
      conv = max(1.0d0, (xval(8, i0 + np - 1) + xval(9, i0 + np - 1) + xval(10, i0 + np - 1)) &
             * ((area / max(1.0d-3, area - topw * dz_ext)) ** 1.3333d0))
      beta = max(1.0d0, xval(23, i0 + np - 1))
      if (present(alpha)) alpha = max(1.0d0, xval(21, i0 + np - 1))
      return
    end if

    lo = 1; hi = np
    do while (hi - lo > 1)
      mid = (lo + hi) / 2
      if (xval(1, i0 + mid - 1) <= z) then
        lo = mid
      else
        hi = mid
      end if
    end do
    w = (z - xval(1, i0 + lo - 1)) / max(1.0d-9, xval(1, i0 + hi - 1) - xval(1, i0 + lo - 1))
    lo = i0 + lo - 1; hi = i0 + hi - 1

    area = (1.0d0 - w) * (xval(2, lo) + xval(3, lo) + xval(4, lo)) + &
           w           * (xval(2, hi) + xval(3, hi) + xval(4, hi))
    a_ch = (1.0d0 - w) * xval(3, lo) + w * xval(3, hi)
    k0   = xval(8, lo) + xval(9, lo) + xval(10, lo)
    k1   = xval(8, hi) + xval(9, hi) + xval(10, hi)
    conv = max(0.5d0, (1.0d0 - w) * k0 + w * k1)
    topw = max(0.5d0, (1.0d0 - w) * xval(17, lo) + w * xval(17, hi))
    beta = max(1.0d0, (1.0d0 - w) * xval(23, lo) + w * xval(23, hi))
    if (present(alpha)) alpha = max(1.0d0, (1.0d0 - w) * xval(21, lo) + w * xval(21, hi))
    area = max(0.05d0, area)
    a_ch = max(0.02d0, a_ch)
  end subroutine interp_htab

  subroutine interp_htab_parts(xs, xval, z_in, alob, ach, arob, klob, kch, krob)
    type(xs_geom_t), intent(in) :: xs
    real(real64), intent(in) :: xval(:, :), z_in
    real(real64), intent(out) :: alob, ach, arob, klob, kch, krob
    integer :: i0, np, lo, hi, mid
    real(real64) :: z, z0, z1, w, dz_ext, topw, area, asc
#ifdef RAS_WITH_SEDIMENT
    z = z_in - xs%z_bed_shift
#else
    z = z_in
#endif
    i0 = xs%i_start; np = xs%n_pts
    if (np <= 0) then
      alob = 0.0d0; ach = 10.0d0; arob = 0.0d0
      klob = 0.0d0; kch = 1000.0d0; krob = 0.0d0
      return
    end if
    z0 = xval(1, i0); z1 = xval(1, i0 + np - 1)
    if (z <= z0) then
      dz_ext = max(0.05d0, 0.05d0 + 0.02d0 * (z0 - z))
      topw = max(0.5d0, xval(17, i0 + min(1, np-1)) * 0.05d0)
      alob = 0.0d0; ach = max(0.05d0, topw * dz_ext); arob = 0.0d0
      klob = 0.0d0; kch = max(0.5d0, (xval(8, i0 + min(1, np-1)) + xval(9, i0 + min(1, np-1)) + &
             xval(10, i0 + min(1, np-1))) * 0.02d0); krob = 0.0d0
      return
    end if
    if (z >= z1) then
      dz_ext = z - z1
      topw = max(1.0d0, xval(17, i0 + np - 1))
      alob = max(0.0d0, max(xval(2, i0 + np - 1), xval(5, i0 + np - 1)))
      ach  = max(0.02d0, max(xval(3, i0 + np - 1), xval(6, i0 + np - 1)) + topw * dz_ext * 0.5d0)
      arob = max(0.0d0, max(xval(4, i0 + np - 1), xval(7, i0 + np - 1)) + topw * dz_ext * 0.5d0)
      area = alob + ach + arob
      asc  = (area / max(1.0d-3, area - topw * dz_ext)) ** 1.3333d0
      klob = max(0.0d0, xval(8, i0 + np - 1)) * asc
      kch  = max(0.0d0, xval(9, i0 + np - 1)) * asc
      krob = max(0.0d0, xval(10, i0 + np - 1)) * asc
      return
    end if
    lo = 1; hi = np
    do while (hi - lo > 1)
      mid = (lo + hi) / 2
      if (xval(1, i0 + mid - 1) <= z) then
        lo = mid
      else
        hi = mid
      end if
    end do
    w = (z - xval(1, i0 + lo - 1)) / max(1.0d-9, xval(1, i0 + hi - 1) - xval(1, i0 + lo - 1))
    lo = i0 + lo - 1; hi = i0 + hi - 1
    alob = max(0.0d0, (1.0d0 - w) * max(xval(2, lo), xval(5, lo)) + w * max(xval(2, hi), xval(5, hi)))
    ach  = max(0.0d0, (1.0d0 - w) * max(xval(3, lo), xval(6, lo)) + w * max(xval(3, hi), xval(6, hi)))
    arob = max(0.0d0, (1.0d0 - w) * max(xval(4, lo), xval(7, lo)) + w * max(xval(4, hi), xval(7, hi)))
    klob = max(0.0d0, (1.0d0 - w) * xval(8, lo) + w * xval(8, hi))
    kch  = max(0.0d0, (1.0d0 - w) * xval(9, lo) + w * xval(9, hi))
    krob = max(0.0d0, (1.0d0 - w) * xval(10, lo) + w * xval(10, hi))
  end subroutine interp_htab_parts

  subroutine sa_vol_area(sa, ve_vals, z, vol, area)
    type(sa_geom_t), intent(in) :: sa
    real(real64), intent(in) :: ve_vals(:, :)
    real(real64), intent(in) :: z
    real(real64), intent(out) :: vol, area
    integer :: lo, hi, mid
    real(real64) :: v0, z0, dz

    if (sa%n_pts < 2 .or. index(sa%mode, 'Elev') == 0) then
      area = sa%avg_area * sa%vol_scale
      vol = area * max(0.0d0, z - sa%min_elev)
      return
    end if

    ! Curves are checked once on input. Use the first segment's slope
    ! when a dry basin fills and the last slope for extrapolation.
    lo = sa%v_start
    hi = lo + sa%n_pts - 1
    do while (hi - lo > 1)
      mid = lo + (hi - lo) / 2
      if (z <= ve_vals(2, mid)) then
        hi = mid
      else
        lo = mid
      end if
    end do
    v0 = ve_vals(1, lo)
    z0 = ve_vals(2, lo)
    dz = ve_vals(2, hi) - z0
    area = (ve_vals(1, hi) - v0) * sa%vol_scale / dz
    vol = v0 * sa%vol_scale + area * max(0.0d0, z - z0)
  end subroutine sa_vol_area

  pure real(real64) function weir_submergence(ratio) result(sub)
    !! HEC-RAS broad-crested / embankment weir submergence factor (FHWA HDS-1 / Bradley 1978):
    !! Free flow (sub=1) up to S=0.76, smooth reduction to 0 as S -> 1.
    real(real64), intent(in) :: ratio
    real(real64) :: u
    if (ratio <= 0.76d0) then
      sub = 1.0d0
    else if (ratio >= 1.0d0) then
      sub = 0.0d0
    else
      u = (ratio - 0.76d0) / 0.24d0
      sub = sqrt(max(0.0d0, 1.0d0 - u * u * sqrt(u)))
    end if
  end function weir_submergence

  pure real(real64) function ogee_weir_factor(h1, h2, h_des) result(fac)
    !! USACE HDC 111-3/111-4 Ogee spillway head-ratio C/C_d and tailwater submergence factor.
    real(real64), intent(in) :: h1, h2, h_des
    real(real64) :: r, c_rat, sr, u, sub
    if (h1 <= 1.0d-6) then
      fac = 0.0d0
      return
    end if
    if (h_des > 1.0d-4) then
      r = max(0.0d0, h1 / h_des)
      if (r <= 1.0d0) then
        c_rat = 0.80d0 + 0.20d0 * (r ** 0.55d0)
      else
        c_rat = min(1.06d0, 1.0d0 + 0.08d0 * (r - 1.0d0))
      end if
    else
      c_rat = 1.0d0
    end if
    if (h2 <= 0.0d0) then
      sub = 1.0d0
    else
      sr = min(0.9999d0, h2 / h1)
      if (sr <= 0.65d0) then
        sub = 1.0d0
      else if (sr >= 1.0d0) then
        sub = 0.0d0
      else
        u = (sr - 0.65d0) / 0.35d0
        sub = sqrt(max(0.0d0, 1.0d0 - u * u))
      end if
    end if
    fac = c_rat * sub
  end function ogee_weir_factor

  real(real64) function weir_flow_sub(z_us, z_ds, crest, coef, length)
    real(real64), intent(in) :: z_us, z_ds, crest, coef, length
    real(real64) :: h1, h2, qf, ratio, sub
    weir_flow_sub = 0.0d0
    if (.not. (z_us == z_us .and. z_ds == z_ds .and. crest == crest .and. coef == coef .and. length == length)) return
    if (z_us >= z_ds) then
      h1 = z_us - crest; h2 = z_ds - crest
      if (h1 <= 1.0d-4) then; weir_flow_sub = 0.0d0; return; end if
      qf = coef * length * (h1 ** 1.5d0)
      if (h2 > 0.0d0) then
        ratio = min(0.9999d0, h2 / h1)
        sub = weir_submergence(ratio)
        qf = qf * sub
      end if
      weir_flow_sub = qf
    else
      h1 = z_ds - crest; h2 = z_us - crest
      if (h1 <= 1.0d-4) then; weir_flow_sub = 0.0d0; return; end if
      qf = coef * length * (h1 ** 1.5d0)
      if (h2 > 0.0d0) then
        ratio = min(0.9999d0, h2 / h1)
        sub = weir_submergence(ratio)
        qf = qf * sub
      end if
      weir_flow_sub = -qf
    end if
  end function weir_flow_sub

  real(real64) function weir_flow_profile_sub(z_us1, z_us2, z_ds, st, prof_sta, prof_elev)
    real(real64), intent(in) :: z_us1, z_us2, z_ds
    type(struct_conn_t), intent(in) :: st
    real(real64), intent(in) :: prof_sta(:), prof_elev(:)
    integer :: k, i0, np
    real(real64) :: s_tot, s0, ds, f0, f1, e0, e1, hw0, hw1, tw0, tw1
    real(real64) :: ha, hb, ta, tb, qseg, frac, h_eff, t_eff, ratio, sub, pa, pb
    if (st%prof_cnt < 2) then
      weir_flow_profile_sub = weir_flow_sub(0.5d0 * (z_us1 + z_us2), z_ds, st%weir_elev, st%weir_coef, st%weir_len)
      return
    end if
    if (max(z_us1, z_us2, z_ds) <= st%prof_min_z) then
      weir_flow_profile_sub = 0.0d0
      return
    end if
    i0 = st%prof_start
    np = st%prof_cnt
    s0 = prof_sta(i0)
    s_tot = max(1.0d-4, prof_sta(i0 + np - 1) - s0)
    weir_flow_profile_sub = 0.0d0
    do k = 0, np - 2
      ds = prof_sta(i0 + k + 1) - prof_sta(i0 + k)
      if (ds <= 1.0d-6) cycle
      e0 = prof_elev(i0 + k); e1 = prof_elev(i0 + k + 1)
      if (max(z_us1, z_us2, z_ds) <= min(e0, e1)) cycle
      if (st%cell_len > 0.0d0) then
        f0 = min(1.0d0, max(0.0d0, (st%hw_dist + prof_sta(i0 + k) - s0) / max(s_tot, st%cell_len)))
        f1 = min(1.0d0, max(0.0d0, (st%hw_dist + prof_sta(i0 + k + 1) - s0) / max(s_tot, st%cell_len)))
      else
        f0 = (prof_sta(i0 + k) - s0) / s_tot
        f1 = (prof_sta(i0 + k + 1) - s0) / s_tot
      end if
      hw0 = (1.0d0 - f0) * z_us1 + f0 * z_us2
      hw1 = (1.0d0 - f1) * z_us1 + f1 * z_us2
      tw0 = z_ds; tw1 = z_ds
      if (0.5d0*(hw0 + hw1) >= 0.5d0*(tw0 + tw1)) then
        ha = hw0 - e0; hb = hw1 - e1; ta = tw0 - e0; tb = tw1 - e1
        if (ha <= 0.0d0 .and. hb <= 0.0d0) cycle
        if (ha > 0.0d0 .and. hb <= 0.0d0) then
          frac = ha / max(1.0d-9, ha - hb)
          ds = ds * frac
          tb = ta + frac * (tb - ta)
          hb = 0.0d0
        else if (hb > 0.0d0 .and. ha <= 0.0d0) then
          frac = hb / max(1.0d-9, hb - ha)
          ds = ds * frac
          ta = tb + frac * (ta - tb)
          ha = 0.0d0
        end if
        if (abs(ha - hb) < 1.0d-5) then
          h_eff = max(0.0d0, 0.5d0 * (ha + hb))
          qseg = st%weir_coef * ds * h_eff * sqrt(h_eff)
        else
          pa = max(0.0d0, ha); pb = max(0.0d0, hb)
          qseg = st%weir_coef * ds * 0.4d0 * (pa * pa * sqrt(pa) - pb * pb * sqrt(pb)) / (ha - hb)
        end if
        h_eff = 0.5d0 * (ha + hb)
        t_eff = 0.5d0 * (ta + tb)
        if (st%is_ogee .and. st%ogee_hd > 1.0d-4 .and. h_eff > 1.0d-5) then
          qseg = qseg * ogee_weir_factor(h_eff, t_eff, st%ogee_hd)
        else if (t_eff > 0.0d0 .and. h_eff > 1.0d-5) then
          ratio = min(0.9999d0, t_eff / h_eff)
          sub = weir_submergence(ratio)
          qseg = qseg * sub
        end if
        weir_flow_profile_sub = weir_flow_profile_sub + qseg
      else
        ha = tw0 - e0; hb = tw1 - e1; ta = hw0 - e0; tb = hw1 - e1
        if (ha <= 0.0d0 .and. hb <= 0.0d0) cycle
        if (ha > 0.0d0 .and. hb <= 0.0d0) then
          frac = ha / max(1.0d-9, ha - hb)
          ds = ds * frac; tb = ta + frac * (tb - ta); hb = 0.0d0
        else if (hb > 0.0d0 .and. ha <= 0.0d0) then
          frac = hb / max(1.0d-9, hb - ha)
          ds = ds * frac; ta = tb + frac * (ta - tb); ha = 0.0d0
        end if
        if (abs(ha - hb) < 1.0d-5) then
          h_eff = max(0.0d0, 0.5d0 * (ha + hb))
          qseg = st%weir_coef * ds * h_eff * sqrt(h_eff)
        else
          pa = max(0.0d0, ha); pb = max(0.0d0, hb)
          qseg = st%weir_coef * ds * 0.4d0 * (pa * pa * sqrt(pa) - pb * pb * sqrt(pb)) / (ha - hb)
        end if
        h_eff = 0.5d0 * (ha + hb)
        t_eff = 0.5d0 * (ta + tb)
        if (st%is_ogee .and. st%ogee_hd > 1.0d-4 .and. h_eff > 1.0d-5) then
          qseg = qseg * ogee_weir_factor(h_eff, t_eff, st%ogee_hd)
        else if (t_eff > 0.0d0 .and. h_eff > 1.0d-5) then
          ratio = min(0.9999d0, t_eff / h_eff)
          sub = weir_submergence(ratio)
          qseg = qseg * sub
        end if
        weir_flow_profile_sub = weir_flow_profile_sub - qseg
      end if
    end do
  end function weir_flow_profile_sub

  real(real64) function interp_pt_curve(st, cidx, hw)
    type(struct_conn_t), intent(in) :: st
    integer, intent(in) :: cidx
    real(real64), intent(in) :: hw
    integer :: last, free_last
    real(real64) :: end_hw, end_q, free_q
    interp_pt_curve = linear_pt_curve(st, cidx, hw)
    if (cidx <= 1 .or. st%pt_cnt(cidx) < 2 .or. st%pt_cnt(1) < 2) return
    last = st%pt_idx(cidx) + st%pt_cnt(cidx)
    end_hw = st%pt_hw(last)
    if (hw <= end_hw) return
    free_last = st%pt_idx(1) + st%pt_cnt(1)
    if (end_hw >= st%pt_hw(free_last)) return
    ! A submerged curve may end exactly at its intersection with the
    ! free-flow curve. Above that joint use the free-flow branch. Both
    ! ordinates in the HDF property table are stored in single precision.
    end_q = st%pt_q(last)
    free_q = linear_pt_curve(st, 1, end_hw)
    if (end_q <= 0.d0 .or. abs(end_q-free_q) > dble(spacing(real(end_q,real32)))) return
    interp_pt_curve = linear_pt_curve(st, 1, hw)
  end function interp_pt_curve

  real(real64) function linear_pt_curve(st, cidx, hw)
    type(struct_conn_t), intent(in) :: st
    integer, intent(in) :: cidx
    real(real64), intent(in) :: hw
    integer :: i0, np, lo, hi, mid
    real(real64) :: w, h0, h1, q0, q1, slope
    i0 = st%pt_idx(cidx) + 1
    np = st%pt_cnt(cidx)
    if (np <= 0) then
      linear_pt_curve = 0.0d0; return
    end if
    if (hw <= st%pt_hw(i0)) then
      linear_pt_curve = st%pt_q(i0); return
    end if
    if (hw >= st%pt_hw(i0 + np - 1)) then
      if (np >= 2) then
        h0 = st%pt_hw(i0 + np - 2); h1 = st%pt_hw(i0 + np - 1)
        q0 = st%pt_q(i0 + np - 2);  q1 = st%pt_q(i0 + np - 1)
        slope = max(0.0d0, (q1 - q0) / max(1.0d-4, h1 - h0))
        linear_pt_curve = q1 + slope * (hw - h1)
      else
        linear_pt_curve = st%pt_q(i0 + np - 1)
      end if
      return
    end if
    lo = 0; hi = np - 1
    do while (hi - lo > 1)
      mid = (lo + hi) / 2
      if (st%pt_hw(i0 + mid) <= hw) then
        lo = mid
      else
        hi = mid
      end if
    end do
    h0 = st%pt_hw(i0 + lo); h1 = st%pt_hw(i0 + hi)
    w = (hw - h0) / max(1.0d-9, h1 - h0)
    linear_pt_curve = (1.0d0 - w) * st%pt_q(i0 + lo) + w * st%pt_q(i0 + hi)
  end function linear_pt_curve

  real(real64) function proptab_flow_sub(z_us, z_ds, st)
    real(real64), intent(in) :: z_us, z_ds
    type(struct_conn_t), intent(in) :: st
    real(real64) :: z1, z2, dh, dir_s, q_ff, q_sub, tw_lo, tw_hi, w, q0, q1
    integer :: k, nc
    proptab_flow_sub = 0.0d0
    if (st%flap_gates == 2 .and. z_us >= z_ds) return
    if (.not. st%has_pt .or. st%pt_nc < 1) return
    if (abs(z_us - z_ds) <= 1.0d-7) return
    if (z_us >= z_ds) then
      dir_s = 1.0d0; z1 = z_us; z2 = z_ds
    else
      if (st%flap_gates == 1) return
      dir_s = -1.0d0; z1 = z_ds; z2 = z_us
    end if
    dh = z1 - z2
    q_ff = max(0.0d0, interp_pt_curve(st, 1, z1))
    nc = st%pt_nc
    if (nc == 1) then
      proptab_flow_sub = dir_s * q_ff; return
    end if
    tw_lo = st%pt_hw(st%pt_idx(2) + 1)
    if (z2 <= tw_lo) then
      ! Below the first tailwater ordinate, free flow is still bounded
      ! by the available head drop. Continue the lowest submerged
      ! curve in delta-head coordinates, as at the top of the table.
      q_sub = max(0.0d0, interp_pt_curve(st, 2, tw_lo + dh))
      proptab_flow_sub = dir_s * min(q_ff, q_sub); return
    end if
    tw_hi = st%pt_hw(st%pt_idx(nc) + 1)
    if (z2 >= tw_hi) then
      q_sub = max(0.0d0, interp_pt_curve(st, nc, tw_hi + dh))
      proptab_flow_sub = dir_s * min(q_ff, q_sub); return
    end if
    do k = 2, nc - 1
      tw_lo = st%pt_hw(st%pt_idx(k) + 1)
      tw_hi = st%pt_hw(st%pt_idx(k+1) + 1)
      if (z2 <= tw_hi) then
        w = (z2 - tw_lo) / max(1.0d-9, tw_hi - tw_lo)
        q0 = max(0.0d0, interp_pt_curve(st, k,   tw_lo + dh))
        q1 = max(0.0d0, interp_pt_curve(st, k+1, tw_hi + dh))
        q_sub = (1.0d0 - w) * q0 + w * q1
        proptab_flow_sub = dir_s * min(q_ff, q_sub)
        return
      end if
    end do
    proptab_flow_sub = dir_s * q_ff
  end function proptab_flow_sub

  real(real64) function gate_flow_sub(z_us, z_ds, gg, b_open, g_acc)
    real(real64), intent(in) :: z_us, z_ds, b_open, g_acc
    type(gate_grp_t), intent(in) :: gg
    real(real64) :: z1, z2, dir_s, h1, h2, b_eff, cd, q_one, q_sub, sub_r, sub_f
    real(real64) :: z_top, z_crest, q_weir_top, q_orif, blend, driving_head
    gate_flow_sub = 0.0d0
    if (gg%openings <= 0 .or. b_open <= 1.0d-4 .or. abs(z_us - z_ds) <= 1.0d-6) return
    if (z_us >= z_ds) then
      dir_s = 1.0d0; z1 = z_us; z2 = z_ds
    else
      dir_s = -1.0d0; z1 = z_ds; z2 = z_us
    end if
    b_eff = min(gg%height, b_open)
    if (gg%method == 2 .or. gg%method == 3) then
      ! Overflow gates: Method=2 Closed Top, Method=3 Open Air
      z_top = gg%invert + gg%height
      z_crest = z_top - b_eff
      h1 = z1 - z_crest
      h2 = z2 - z_crest
      if (h1 <= 1.0d-4) return
      q_one = gg%weir_cd * gg%width * (h1 ** 1.5d0)
      if (h2 > 0.0d0) then
        sub_r = min(0.9999d0, h2 / h1)
        q_one = q_one * (max(0.0d0, 1.0d0 - sub_r ** 1.5d0) ** 0.385d0)
      end if
      if (gg%method == 2 .and. z1 > z_top) then
        cd = merge(gg%sluice_cd, 0.6d0, gg%sluice_cd > 0.0d0)
        q_orif = cd * gg%width * b_eff * sqrt(2.0d0 * g_acc * max(1.0d-6, z1 - max(z2, z_crest)))
        if (z1 < z_top + 0.25d0 * b_eff) then
          q_weir_top = gg%weir_cd * gg%width * (b_eff ** 1.5d0)
          if (h2 > 0.0d0) then
            sub_r = min(0.9999d0, h2 / max(1.0d-4, b_eff))
            q_weir_top = q_weir_top * (max(0.0d0, 1.0d0 - sub_r ** 1.5d0) ** 0.385d0)
          end if
          blend = (z1 - z_top) / max(1.0d-4, 0.25d0 * b_eff)
          q_one = (1.0d0 - blend) * q_weir_top + blend * q_orif
        else
          q_one = q_orif
        end if
      end if
      gate_flow_sub = dir_s * dble(gg%openings) * q_one
      return
    end if
    h1 = z1 - gg%invert
    h2 = z2 - gg%invert
    if (h1 <= 1.0d-4) return
    if (b_eff <= 0.0d0) return
    ! Blend weir and gate discharges across the H/B = 1 to 1.25
    ! transition so the implicit solve sees a continuous rating.
    if (h1 < 1.25d0 * b_eff) then
      ! The sill has its own crest shape, independent of the enclosing dam.
      q_weir_top = gg%weir_cd * gg%width * (h1 ** 1.5d0)
      if (gg%ogee_sill) then
        q_weir_top = q_weir_top * ogee_weir_factor(h1, h2, gg%sill_design_head)
      else
        q_weir_top = q_weir_top * weir_submergence(h2 / h1)
      end if
    end if
    if (h1 <= b_eff) then
      q_one = q_weir_top
    else
      cd = merge(gg%radial_cd, gg%sluice_cd, gg%method == 0)
      driving_head = h1 - 0.5d0 * b_eff
      ! Head Reference = 0 uses the sill, 1 the opening centre.
      ! Preserve the previous routing convention when not specified.
      if (gg%head_reference == 0 .or. (gg%head_reference < 0 .and. gg%sill_head)) driving_head = h1
      q_one = cd * gg%width * (b_eff ** gg%open_exp) * sqrt(2.0d0 * g_acc) * &
              (max(1.0d-6, driving_head) ** gg%head_exp)
      if (h2 > 0.5d0 * b_eff) then
        ! Transition / submerged orifice
        sub_r = h2 / h1
        q_sub = gg%orif_cd * gg%width * b_eff * sqrt(2.0d0 * g_acc * max(0.0d0, h1 - h2))
        if (sub_r >= 0.8d0) then
          q_one = q_sub
        else if (sub_r > 0.67d0) then
          ! Hydraulic Reference Manual 7.0, Gated Spillways, transition flow.
          ! Both terms use the same difference between energy and tailwater.
          sub_f = (sub_r - 0.67d0) / 0.13d0
          q_one = cd*gg%width*b_eff*sqrt(6.d0*g_acc*(h1-h2))
          q_one = (1.d0-sub_f)*q_one+sub_f*q_sub
        end if
      end if
      if (h1 < 1.25d0 * b_eff) then
        blend = 4.0d0 * (h1 / b_eff - 1.0d0)
        q_one = (1.0d0 - blend) * q_weir_top + blend * q_one
      end if
    end if
    gate_flow_sub = dir_s * dble(gg%openings) * q_one
  end function gate_flow_sub

#ifdef RAS_WITH_SEDIMENT
  real(real64) function lateral_gate_flow(z_us, z_ds, structure, ggs, ngg, gravity) result(flow)
    real(real64), intent(in) :: z_us, z_ds, gravity
    integer, intent(in) :: structure, ngg
    type(gate_grp_t), intent(in) :: ggs(:)
    integer :: group
    flow = 0.0d0
    do group = 1, ngg
      if (ggs(group)%str_idx /= structure .or. .not. ggs(group)%use_ctrl_open) cycle
      flow = flow + gate_flow_sub(z_us, z_ds, ggs(group), ggs(group)%ctrl_open, gravity)
    end do
  end function lateral_gate_flow
#endif

  real(real64) function gw_xs_contact(xs_k, xval, z_k, z_gw)
    type(xs_geom_t), intent(in) :: xs_k
    real(real64), intent(in) :: xval(:, :), z_k, z_gw
    real(real64) :: aw, ag, kk, twk, ack, btk
    call interp_htab(xs_k, xval, z_k, aw, kk, twk, ack, btk)
    if (z_gw <= xs_k%z_min) then
      gw_xs_contact = aw
    else if (z_gw < z_k) then
      call interp_htab(xs_k, xval, z_gw, ag, kk, twk, ack, btk)
      gw_xs_contact = max(0.0d0, aw - ag)
    else
      gw_xs_contact = twk * (z_k - z_gw)
    end if
  end function gw_xs_contact

  real(real64) function culvert_flow_sub(z_us, z_ds, st, g_acc, phi_u)
    real(real64), intent(in) :: z_us, z_ds, g_acc, phi_u
    type(struct_conn_t), intent(in) :: st
    real(real64) :: z1, z2, inv1, inv2, hu, hd, rise, span, area_f, peri_f, r_f
    real(real64) :: k_tot, eff_tw, dh, q_out, q_in, q_bar, dir_s, pi_v
    real(real64) :: h_m, th_c, a_w, p_w, r_w, k_w
    real(real64) :: yc_lo, yc_hi, yc_m, a_c, t_c, e_c, q_crit, q_orif, w_bl
    integer :: ic
    if (st%has_pt) then
      culvert_flow_sub = proptab_flow_sub(z_us, z_ds, st); return
    end if
    if (st%flap_gates == 2 .and. z_us >= z_ds) then
      culvert_flow_sub = 0.0d0
      return
    end if
    if (st%culv_nbar <= 0 .or. st%culv_rise <= 1.0d-3) then
      culvert_flow_sub = 0.0d0; return
    end if
    pi_v = 3.141592653589793d0
    rise = st%culv_rise
    span = max(0.1d0, st%culv_span)
    if (st%culv_shape == 1) then
      area_f = 0.25d0 * pi_v * rise * rise
      peri_f = pi_v * rise
    else
      area_f = span * rise
      peri_f = 2.0d0 * (span + rise)
    end if
    r_f = max(0.02d0, area_f / max(0.1d0, peri_f))
    k_tot = max(0.5d0, st%culv_ke + st%culv_kx + &
         (2.0d0 * g_acc * (st%culv_mann ** 2) * max(1.0d0, st%culv_len)) / &
         max(1.0d-4, (phi_u ** 2) * (r_f ** 1.3333333d0)))

    if (z_us >= z_ds) then
      dir_s = 1.0d0; z1 = z_us; z2 = z_ds; inv1 = st%culv_z_us; inv2 = st%culv_z_ds
    else
      if (st%flap_gates == 1) then
        culvert_flow_sub = 0.0d0; return
      end if
      dir_s = -1.0d0; z1 = z_ds; z2 = z_us; inv1 = st%culv_z_ds; inv2 = st%culv_z_us
    end if
    hu = max(0.0d0, z1 - inv1)
    hd = max(0.0d0, z2 - inv2)
    if (hu <= 1.0d-4 .or. z1 - z2 <= 1.0d-6) then
      culvert_flow_sub = 0.0d0; return
    end if

    ! Inlet control: exact critical-flow energy head E_c(y_c) = y_c + (1+ke)*A/(2*T) = hu
    ! blending smoothly into FHWA HDS-5 submerged-inlet orifice control above hu = 0.85*rise
    yc_lo = 1.0d-5 * rise
    yc_hi = min(hu, 0.94d0 * rise)
    do ic = 1, 18
      yc_m = 0.5d0 * (yc_lo + yc_hi)
      if (st%culv_shape == 1) then
        th_c = 2.0d0 * acos(max(-1.0d0, min(1.0d0, 1.0d0 - 2.0d0 * (yc_m / rise))))
        a_c = max(1.0d-6, 0.125d0 * rise * rise * (th_c - sin(th_c)))
        t_c = max(1.0d-4, rise * sin(0.5d0 * th_c))
      else
        a_c = max(1.0d-6, span * yc_m)
        t_c = span
      end if
      e_c = yc_m + (1.0d0 + max(0.0d0, st%culv_ke)) * a_c / (2.0d0 * t_c)
      if (e_c < hu) then
        yc_lo = yc_m
      else
        yc_hi = yc_m
      end if
    end do
    yc_m = 0.5d0 * (yc_lo + yc_hi)
    if (st%culv_shape == 1) then
      th_c = 2.0d0 * acos(max(-1.0d0, min(1.0d0, 1.0d0 - 2.0d0 * (yc_m / rise))))
      a_c = max(1.0d-6, 0.125d0 * rise * rise * (th_c - sin(th_c)))
      t_c = max(1.0d-4, rise * sin(0.5d0 * th_c))
    else
      a_c = max(1.0d-6, span * yc_m)
      t_c = span
    end if
    q_crit = dble(st%culv_nbar) * a_c * sqrt(g_acc * a_c / t_c)
    q_orif = dble(st%culv_nbar) * (0.62d0 / sqrt(1.0d0 + 0.5d0 * max(0.0d0, st%culv_ke - 0.2d0))) * &
             area_f * sqrt(2.0d0 * g_acc * max(0.0d0, hu - 0.65d0 * rise))
    if (hu <= 0.85d0 * rise) then
      q_in = q_crit
    else if (hu >= 1.25d0 * rise) then
      q_in = q_orif
    else
      w_bl = (hu - 0.85d0 * rise) / (0.40d0 * rise)
      q_in = (1.0d0 - w_bl) * q_crit + w_bl * q_orif
    end if

    if (hu < rise) then
      ! Partly-full barrel outlet control
      h_m = max(0.02d0 * rise, min(rise, 0.5d0 * (hu + min(rise, max(0.5d0 * hu, hd)))))
      if (st%culv_shape == 1) then
        th_c = 2.0d0 * acos(max(-1.0d0, min(1.0d0, 1.0d0 - 2.0d0 * (h_m / rise))))
        a_w = max(1.0d-4, 0.125d0 * rise * rise * (th_c - sin(th_c)))
        p_w = max(0.05d0, 0.5d0 * rise * th_c)
      else
        a_w = max(1.0d-4, span * h_m)
        p_w = max(0.05d0, span + 2.0d0 * h_m)
      end if
      r_w = max(0.01d0, a_w / p_w)
      k_w = max(0.5d0, st%culv_ke + st%culv_kx + &
           (2.0d0 * g_acc * (st%culv_mann ** 2) * max(1.0d0, st%culv_len)) / &
           max(1.0d-4, (phi_u ** 2) * (r_w ** 1.3333333d0)))
      eff_tw = max(z2, inv2 + min(0.65d0 * hu, 0.65d0 * rise))
      dh = max(0.0d0, z1 - eff_tw)
      q_out = dble(st%culv_nbar) * a_w * sqrt(2.0d0 * g_acc * dh / k_w)
      q_bar = min(q_out, q_in)
    else
      ! Full-barrel outlet control vs inlet control
      eff_tw = max(z2, inv2 + 0.75d0 * rise)
      dh = max(0.0d0, z1 - eff_tw)
      q_out = dble(st%culv_nbar) * area_f * sqrt(2.0d0 * g_acc * dh / k_tot)
      q_bar = min(q_out, q_in)
    end if
    culvert_flow_sub = dir_s * q_bar
  end function culvert_flow_sub

  real(real64) function culv_grps_flow_sub(z_us, z_ds, str_i, st, cgs, ncg, g_acc, phi_u) result(q_tot)
    real(real64), intent(in) :: z_us, z_ds, g_acc, phi_u
    integer, intent(in) :: str_i, ncg
    type(struct_conn_t), intent(in) :: st
    type(culv_grp_t), intent(in) :: cgs(:)
    type(struct_conn_t) :: tmp_st
    integer :: ci
    logical :: any_cg

    if (st%has_pt) then
      q_tot = proptab_flow_sub(z_us, z_ds, st)
      return
    end if
    q_tot = 0.0d0
    any_cg = .false.
    do ci = 1, ncg
      if (cgs(ci)%str_idx == str_i) then
        any_cg = .true.
        tmp_st%has_pt     = .false.
        tmp_st%culv_shape = cgs(ci)%shape
        tmp_st%culv_nbar  = cgs(ci)%nbar
        tmp_st%culv_rise  = cgs(ci)%rise
        tmp_st%culv_span  = cgs(ci)%span
        tmp_st%culv_len   = cgs(ci)%len
        tmp_st%culv_mann  = cgs(ci)%mann
        tmp_st%culv_ke    = cgs(ci)%ke
        tmp_st%culv_kx    = cgs(ci)%kx
        tmp_st%culv_z_us  = cgs(ci)%z_us
        tmp_st%culv_z_ds  = cgs(ci)%z_ds
        tmp_st%flap_gates = cgs(ci)%flap_gates
        q_tot = q_tot + culvert_flow_sub(z_us, z_ds, tmp_st, g_acc, phi_u)
      end if
    end do
    if (.not. any_cg) q_tot = culvert_flow_sub(z_us, z_ds, st, g_acc, phi_u)
  end function culv_grps_flow_sub

  real(real64) function bridge_flow_sub(z_us, z_ds, st, g_acc, xs_u, xs_d, xval)
    real(real64), intent(in) :: z_us, z_ds, g_acc, xval(:, :)
    type(struct_conn_t), intent(in) :: st
    type(xs_geom_t), intent(in) :: xs_u, xs_d
    real(real64) :: z1, z2, dir_s, dh, a_open, h_op, a1, k1, tw1, ac1, bt1
    real(real64) :: q_free, q_press, w_sub, z_low, z_bed, eff_d, eff_tw
    if (st%has_pt) then
      bridge_flow_sub = proptab_flow_sub(z_us, z_ds, st); return
    end if
    if (st%br_area <= 1.0d-2 .or. st%br_low_chord <= st%br_bed_z) then
      bridge_flow_sub = 0.0d0; return
    end if
    if (z_us >= z_ds) then
      dir_s = 1.0d0; z1 = z_us; z2 = z_ds
    else
      dir_s = -1.0d0; z1 = z_ds; z2 = z_us
    end if
    dh = z1 - z2
    if (dh <= 1.0d-6) then
      bridge_flow_sub = 0.0d0; return
    end if
    z_bed = st%br_bed_z; z_low = st%br_low_chord
    h_op = max(0.1d0, z_low - z_bed)
    if (z1 <= z_bed + 1.0d-4) then
      bridge_flow_sub = 0.0d0; return
    end if

    call interp_htab(xs_u, xval, 0.5d0 * (z1 + z2), a1, k1, tw1, ac1, bt1)
    a_open = min(st%br_area, max(0.05d0, st%br_width * min(h_op, max(0.0d0, z1 - z_bed))))
    eff_d = max(0.05d0, min(h_op, z1 - z_bed))
    ! Free/contraction headloss through bridge opening
    q_free = a_open * sqrt(2.0d0 * g_acc * dh / max(0.4d0, 1.0d0 / (st%br_cd ** 2)))
    if (k1 > 1.0d0) then
      q_free = min(q_free, k1 * sqrt(dh / max(10.0d0, xs_u%len_ch)))
    end if
    ! Pressure orifice flow when HW >= low chord
    if (z1 >= z_low) then
      eff_tw = max(z2, z_bed + 0.5d0 * h_op)
      q_press = st%br_cd * st%br_area * sqrt(2.0d0 * g_acc * max(0.0d0, z1 - eff_tw))
      w_sub = min(1.0d0, (z1 - z_low) / max(0.5d0, 0.2d0 * h_op))
      bridge_flow_sub = dir_s * ((1.0d0 - w_sub) * q_free + w_sub * q_press)
    else
      bridge_flow_sub = dir_s * q_free
    end if
  end function bridge_flow_sub

  subroutine solve_linear_dense(n, A, b)
    integer, intent(in) :: n
    real(real64), intent(inout) :: A(n, n), b(n)
    integer :: i, j, k, piv, nz_cnt
    integer :: nz_cols(n)
    real(real64) :: maxv, tmp, fac
    do k = 1, n - 1
      piv = k
      maxv = abs(A(k, k))
      do i = k + 1, n
        if (abs(A(i, k)) > maxv) then
          maxv = abs(A(i, k))
          piv = i
        end if
      end do
      if (maxv < 1.0d-18) then
        A(k, k) = 1.0d-10
        piv = k
      end if
      if (piv /= k) then
        do j = k, n
          tmp = A(k, j); A(k, j) = A(piv, j); A(piv, j) = tmp
        end do
        tmp = b(k); b(k) = b(piv); b(piv) = tmp
      end if
      ! Collect nonzero columns in pivot row k to preserve sparsity during elimination
      nz_cnt = 0
      do j = k + 1, n
        if (abs(A(k, j)) > 1.0d-30) then
          nz_cnt = nz_cnt + 1
          nz_cols(nz_cnt) = j
        end if
      end do
      do i = k + 1, n
        if (abs(A(i, k)) < 1.0d-30) cycle
        fac = A(i, k) / A(k, k)
        A(i, k) = 0.0d0
        do j = 1, nz_cnt
          A(i, nz_cols(j)) = A(i, nz_cols(j)) - fac * A(k, nz_cols(j))
        end do
        b(i) = b(i) - fac * b(k)
      end do
    end do
    if (abs(A(n, n)) < 1.0d-18) A(n, n) = 1.0d-10
    do i = n, 1, -1
      tmp = b(i)
      do j = i + 1, n
        if (abs(A(i, j)) > 1.0d-30) tmp = tmp - A(i, j) * b(j)
      end do
      b(i) = tmp / A(i, i)
    end do
  end subroutine solve_linear_dense

  real(real64) function find_normal_wse(xs, xval, q_target, slope)
    type(xs_geom_t), intent(in) :: xs
    real(real64), intent(in) :: xval(:, :)
    real(real64), intent(in) :: q_target, slope
    real(real64) :: z_lo, z_hi, z_mid, area, conv, tw, ac, bt, q_calc, s_eff
    integer :: it
    s_eff = max(1.0d-6, slope)
    z_lo = xs%z_min + 0.05d0
    z_hi = xs%z_max + 20.0d0
    do it = 1, 40
      z_mid = 0.5d0 * (z_lo + z_hi)
      call interp_htab(xs, xval, z_mid, area, conv, tw, ac, bt)
      q_calc = conv * sqrt(s_eff)
      if (q_calc < abs(q_target)) then
        z_lo = z_mid
      else
        z_hi = z_mid
      end if
    end do
    find_normal_wse = 0.5d0 * (z_lo + z_hi)
  end function find_normal_wse

  ! The steady backwater pass starts on the subcritical branch. Locate
  ! the lowest energy on the HTAB before refining the surrounding interval.
  real(real64) function critical_stage(xs, xval, flow, gravity) result(stage)
    type(xs_geom_t), intent(in) :: xs
    real(real64), intent(in) :: xval(:, :), flow, gravity
    real(real64) :: lo, hi, left, right, head, min_head, area, alpha
    integer :: first, last, k, best

    first = xs%i_start
    last = first + xs%n_pts - 1
    stage = xs%z_min
    if (abs(flow) < 1.0d-12 .or. last <= first) return
    min_head = huge(1.0d0)
    best = first
    do k = first, last
      area = sum(xval(2:4,k))
      if (area <= 0.0d0) cycle
      alpha = max(1.0d0, xval(21,k))
      head = xval(1,k) + alpha * (flow / area)**2 / (2.0d0 * gravity)
      if (head < min_head) then
        best = k
        min_head = head
      end if
    end do
    lo = xval(1,max(first, best-1))
    hi = xval(1,min(last, best+1))
    if (best == last) then
      do k = 1, 20
        if (energy(hi + (hi-lo)) >= energy(hi)) exit
        hi = hi + (hi-lo)
      end do
    end if
    do k = 1, 60
      if (hi - lo < 1.0d-8) exit
      left = lo + (hi-lo) / 3.0d0
      right = hi - (hi-lo) / 3.0d0
      if (energy(left) < energy(right)) then
        hi = right
      else
        lo = left
      end if
    end do
    stage = 0.5d0 * (lo + hi)
    if (min_head < energy(stage)) stage = xval(1,best)
  contains
    real(real64) function energy(z)
      real(real64), intent(in) :: z
      real(real64) :: a, conveyance, top_width, channel_area, beta, coefficient
      call interp_htab(xs, xval, z, a, conveyance, top_width, channel_area, beta, coefficient)
      energy = z + coefficient * (flow / a)**2 / (2.0d0 * gravity)
    end function energy
  end function critical_stage

  pure real(real64) function inertia_factor(enabled, froude, threshold, exponent) result(factor)
    logical, intent(in) :: enabled
    real(real64), intent(in) :: froude, threshold
    integer, intent(in) :: exponent
    if (.not. enabled) then
      factor = 1.0d0
    else if (abs(froude) >= threshold) then
      factor = 0.0d0
    else
      factor = 1.0d0 - (abs(froude) / threshold)**exponent
    end if
  end function inertia_factor

  ! HEC-RAS Hydraulic Reference, Linearized Implicit Finite Difference
  ! Equations, Table 2. Hold beta and signed velocity at the preceding step.
  pure real(real64) function momentum_flux(q_old, q_new, area, beta, theta) result(flux)
    real(real64), intent(in) :: q_old, q_new, area, beta, theta
    flux = beta * (q_old / max(0.5d0, area)) * ((1.0d0 - theta) * q_old + theta * q_new)
  end function momentum_flux

  !> Evaluate total steady discharge across an inline 1D structure (kind 1=inline weir/gates/culverts/outlets,
  !> 4=culvert+weir or prop table, 5=bridge+weir or prop table) for given US/DS water levels.
  real(real64) function inline_struct_q(st, zu, zd, xs_u, xs_d, xval, prof_sta, prof_elev, &
       ggs, ngg, cgs, ncg, str_i, bcs, t_curr, g, phi_u, approach_q) result(qw)
    real(real64), optional, intent(in) :: approach_q
    real(real64) :: gate_zu, gate_zd, energy_factor
    type(struct_conn_t), intent(in) :: st
    real(real64), intent(in) :: zu, zd, xval(:, :), prof_sta(:), prof_elev(:), t_curr, g, phi_u
    type(xs_geom_t), intent(in) :: xs_u, xs_d
    type(gate_grp_t), intent(in) :: ggs(:)
    type(culv_grp_t), intent(in) :: cgs(:)
    integer, intent(in) :: ngg, ncg, str_i
    type(hydro_bc_t), intent(in) :: bcs(MAX_BC)
    integer :: gi
    real(real64) :: b_open, q_w0, au, ku, twu, acu, btu, hv_u

    if (st%kind == 1) then
      qw = weir_flow_profile_sub(zu, zu, zd, st, prof_sta, prof_elev)
      if (st%is_ogee .and. st%ogee_hd > 1.0d-4 .and. zu > zd) then
        call interp_htab(xs_u, xval, zu, au, ku, twu, acu, btu)
        if (au > 1.0d0) then
          q_w0 = qw
          hv_u = min(2.0d0, btu * (q_w0 / au) ** 2 / (2.0d0 * g))
          qw = weir_flow_profile_sub(zu + hv_u, zu + hv_u, zd, st, prof_sta, prof_elev)
        end if
      end if
      do gi = 1, ngg
        if (ggs(gi)%str_idx == str_i) then
          if (ggs(gi)%use_ctrl_open) then
            b_open = ggs(gi)%ctrl_open
          else if (ggs(gi)%bc_idx > 0) then
            b_open = eval_ts(bcs(ggs(gi)%bc_idx), t_curr)
          else
            b_open = 0.0d0
          end if
          gate_zu = zu
          gate_zd = zd
          ! Add the velocity head at the approach section only. The
          ! submerged orifice uses the water surface at the outlet.
          if (present(approach_q) .and. ggs(gi)%method <= 1 .and. b_open > 0.d0) then
            if (zu > zd .and. approach_q > 0.d0 .and. zu > xs_u%z_min) then
              call interp_htab(xs_u, xval, zu, au, ku, twu, acu, btu, energy_factor)
              if (au > 0.d0) gate_zu = zu + energy_factor*(approach_q/au)**2/(2.d0*g)
            else if (zd > zu .and. approach_q < 0.d0 .and. zd > xs_d%z_min) then
              call interp_htab(xs_d, xval, zd, au, ku, twu, acu, btu, energy_factor)
              if (au > 0.d0) gate_zd = zd + energy_factor*(approach_q/au)**2/(2.d0*g)
            end if
          end if
          qw = qw + gate_flow_sub(gate_zu, gate_zd, ggs(gi), b_open, g)
        end if
      end do
      qw = qw + culv_grps_flow_sub(zu, zd, str_i, st, cgs, ncg, g, phi_u)
      if (st%outlet_rc_idx > 0 .and. zu > zd) then
        qw = qw + max(0.0d0, eval_rating_curve(bcs(st%outlet_rc_idx), zu))
      end if
      if (st%outlet_bc_idx > 0 .and. zu > xs_u%z_min + 0.05d0) then
        qw = qw + max(0.0d0, eval_ts(bcs(st%outlet_bc_idx), t_curr))
      end if
    else if (st%kind == 4) then
      if (st%has_pt) then
        qw = proptab_flow_sub(zu, zd, st)
      else
        qw = culv_grps_flow_sub(zu, zd, str_i, st, cgs, ncg, g, phi_u) + &
             weir_flow_profile_sub(zu, zu, zd, st, prof_sta, prof_elev)
      end if
    else
      if (st%has_pt) then
        qw = proptab_flow_sub(zu, zd, st)
      else
        qw = bridge_flow_sub(zu, zd, st, g, xs_u, xs_d, xval) + &
             weir_flow_profile_sub(zu, zu, zd, st, prof_sta, prof_elev)
      end if
    end if
  end function inline_struct_q

  !> Evaluate lateral structure discharge (weir segments + culvert groups) assigned specifically to river cell `ii`.
  !> Summing over ii = st%xs_us .. st%xs_end gives the exact total lateral exchange into/out of the connected SA.
  real(real64) function lateral_struct_cell_q(ii, st, str_i, xs, zv, z_sa, prof_sta, prof_elev, &
       cgs, ncg, g, phi_u, gates) result(q_cell)
    integer, intent(in) :: ii, str_i, ncg
    type(struct_conn_t), intent(in) :: st
    type(xs_geom_t), intent(in) :: xs(:)
    real(real64), intent(in) :: zv(:), z_sa, prof_sta(:), prof_elev(:), g, phi_u
    type(culv_grp_t), intent(in) :: cgs(:)

    type(gate_grp_t), optional, intent(in) :: gates(:)
    integer :: gi, opening
    real(real64) :: distance, fraction, headwater
    type(struct_conn_t) :: tmp_st
    integer :: cc, k, i0, np, ci, xs_e
    real(real64) :: d0, d1, len_c, s0, s_tot, seg_a, seg_b, ov_a, ov_b, ds, fa, fb
    real(real64) :: e0, e1, ea, eb, hw0, hw1, ha, hb, ta, tb, frac, h_eff, t_eff, qseg, pa, pb, ratio, sub
    real(real64) :: d_culv, f_c, z_hw
    logical :: any_cg

    q_cell = 0.0d0
    xs_e = max(st%xs_us, st%xs_end)
    if (st%xs_us < 1 .or. ii < st%xs_us .or. ii > xs_e) return
    if (ii + 1 > size(zv)) return

    ! Compute cumulative channel distance [d0, d1] of cell ii from st%xs_us
    d0 = 0.0d0
    do cc = st%xs_us, ii - 1
      d0 = d0 + max(1.0d0, xs(cc)%len_ch)
    end do
    len_c = max(1.0d0, xs(ii)%len_ch)
    d1 = d0 + len_c

    ! 1. Weir profile segments overlapping [d0, d1] (if single-cell, keep exact weir_flow_profile_sub)
    if (xs_e == st%xs_us) then
      q_cell = q_cell + weir_flow_profile_sub(zv(ii), zv(ii + 1), z_sa, st, prof_sta, prof_elev)
    else if (st%prof_cnt >= 2) then
      if (max(zv(ii), zv(ii + 1), z_sa) > st%prof_min_z) then
        i0 = st%prof_start
        np = st%prof_cnt
        s0 = prof_sta(i0)
        s_tot = max(1.0d-4, prof_sta(i0 + np - 1) - s0)
        do k = 0, np - 2
          seg_a = st%hw_dist + (prof_sta(i0 + k)     - s0)
          seg_b = st%hw_dist + (prof_sta(i0 + k + 1) - s0)
          if (seg_b <= seg_a + 1.0d-6) cycle
          ov_a = max(seg_a, d0)
          ov_b = min(seg_b, merge(1.0d30, d1, ii == xs_e))
          if (ii == st%xs_us .and. seg_a < d0) ov_a = seg_a
          if (ov_b <= ov_a + 1.0d-6) cycle
          e0 = prof_elev(i0 + k); e1 = prof_elev(i0 + k + 1)
          fa = (ov_a - seg_a) / (seg_b - seg_a)
          fb = (ov_b - seg_a) / (seg_b - seg_a)
          ea = e0 + fa * (e1 - e0)
          eb = e0 + fb * (e1 - e0)
          if (max(zv(ii), zv(ii + 1), z_sa) <= min(ea, eb)) cycle
          ds = ov_b - ov_a
          hw0 = zv(ii) + min(1.0d0, max(0.0d0, (ov_a - d0) / len_c)) * (zv(ii + 1) - zv(ii))
          hw1 = zv(ii) + min(1.0d0, max(0.0d0, (ov_b - d0) / len_c)) * (zv(ii + 1) - zv(ii))
          if (0.5d0 * (hw0 + hw1) >= z_sa) then
            ha = hw0 - ea; hb = hw1 - eb; ta = z_sa - ea; tb = z_sa - eb
            if (ha <= 0.0d0 .and. hb <= 0.0d0) cycle
            if (ha > 0.0d0 .and. hb <= 0.0d0) then
              frac = ha / max(1.0d-9, ha - hb); ds = ds * frac; tb = ta + frac * (tb - ta); hb = 0.0d0
            else if (hb > 0.0d0 .and. ha <= 0.0d0) then
              frac = hb / max(1.0d-9, hb - ha); ds = ds * frac; ta = tb + frac * (ta - tb); ha = 0.0d0
            end if
            if (abs(ha - hb) < 1.0d-5) then
              h_eff = max(0.0d0, 0.5d0 * (ha + hb))
              qseg = st%weir_coef * ds * h_eff * sqrt(h_eff)
            else
              pa = max(0.0d0, ha); pb = max(0.0d0, hb)
              qseg = st%weir_coef * ds * 0.4d0 * (pa * pa * sqrt(pa) - pb * pb * sqrt(pb)) / (ha - hb)
            end if
            h_eff = 0.5d0 * (ha + hb); t_eff = 0.5d0 * (ta + tb)
            if (t_eff > 0.0d0 .and. h_eff > 1.0d-5) then
              ratio = min(0.9999d0, t_eff / h_eff)
              sub = weir_submergence(ratio)
              qseg = qseg * sub
            end if
            q_cell = q_cell + qseg
          else
            ha = z_sa - ea; hb = z_sa - eb; ta = hw0 - ea; tb = hw1 - eb
            if (ha <= 0.0d0 .and. hb <= 0.0d0) cycle
            if (ha > 0.0d0 .and. hb <= 0.0d0) then
              frac = ha / max(1.0d-9, ha - hb); ds = ds * frac; tb = ta + frac * (tb - ta); hb = 0.0d0
            else if (hb > 0.0d0 .and. ha <= 0.0d0) then
              frac = hb / max(1.0d-9, hb - ha); ds = ds * frac; ta = tb + frac * (ta - tb); ha = 0.0d0
            end if
            if (abs(ha - hb) < 1.0d-5) then
              h_eff = max(0.0d0, 0.5d0 * (ha + hb))
              qseg = st%weir_coef * ds * h_eff * sqrt(h_eff)
            else
              pa = max(0.0d0, ha); pb = max(0.0d0, hb)
              qseg = st%weir_coef * ds * 0.4d0 * (pa * pa * sqrt(pa) - pb * pb * sqrt(pb)) / (ha - hb)
            end if
            h_eff = 0.5d0 * (ha + hb); t_eff = 0.5d0 * (ta + tb)
            if (t_eff > 0.0d0 .and. h_eff > 1.0d-5) then
              ratio = min(0.9999d0, t_eff / h_eff)
              sub = weir_submergence(ratio)
              qseg = qseg * sub
            end if
            q_cell = q_cell - qseg
          end if
        end do
      end if
    else
      ! Uniform crest without profile: distribute proportionally across cell length
      ov_a = max(st%hw_dist, d0)
      ov_b = min(st%hw_dist + st%weir_len, merge(1.0d30, d1, ii == xs_e))
      if (ov_b > ov_a + 1.0d-6) then
        z_hw = zv(ii) + min(1.0d0, max(0.0d0, (0.5d0 * (ov_a + ov_b) - d0) / len_c)) * (zv(ii + 1) - zv(ii))
        q_cell = q_cell + weir_flow_sub(z_hw, z_sa, st%weir_elev, st%weir_coef, ov_b - ov_a)
      end if
    end if

    ! Route each lateral gate opening from its own river cell. The river
    ! and storage residuals call this same function with opposite signs.
    if (present(gates)) then
      do gi = 1, size(gates)
        associate (gate => gates(gi))
          if (gate%str_idx /= str_i .or. .not. gate%use_ctrl_open) cycle
          if (.not. allocated(gate%centers)) then
            if (ii == st%xs_us) q_cell = q_cell + gate_flow_sub(zv(ii), z_sa, gate, gate%ctrl_open, g)
            cycle
          end if
          do opening = 1, gate%openings
            distance = st%hw_dist + gate%centers(opening)
            if (distance < d0 .and. ii /= st%xs_us) cycle
            if (distance >= d1 .and. ii /= xs_e) cycle
            fraction = max(0.d0, min(1.d0, (distance - d0) / len_c))
            headwater = (1.d0 - fraction) * zv(ii) + fraction * zv(ii+1)
            q_cell = q_cell + gate_flow_sub(headwater, z_sa, gate, gate%ctrl_open, g) / gate%openings
          end do
        end associate
      end do
    end if

    ! 2. Lateral culvert groups placed at their exact river station d_culv = hw_dist + sta
    if (st%has_pt) then
      if (ii == st%xs_us) q_cell = q_cell + proptab_flow_sub(zv(ii), z_sa, st)
      return
    end if
    any_cg = .false.
    do ci = 1, ncg
      if (cgs(ci)%str_idx == str_i) then
        any_cg = .true.
        if (cgs(ci)%sta >= 0.0d0) then
          d_culv = st%hw_dist + cgs(ci)%sta
        else if (xs_e > st%xs_us) then
          d_culv = st%hw_dist + 0.5d0 * st%weir_len
        else
          d_culv = 0.0d0
        end if
        if ((d_culv >= d0 .and. d_culv < d1) .or. &
            (ii == st%xs_us .and. d_culv < d0) .or. &
            (ii == xs_e .and. d_culv >= d1)) then
          f_c = min(1.0d0, max(0.0d0, (d_culv - d0) / len_c))
          z_hw = (1.0d0 - f_c) * zv(ii) + f_c * zv(ii + 1)
          tmp_st%has_pt     = .false.
          tmp_st%culv_shape = cgs(ci)%shape
          tmp_st%culv_nbar  = cgs(ci)%nbar
          tmp_st%culv_rise  = cgs(ci)%rise
          tmp_st%culv_span  = cgs(ci)%span
          tmp_st%culv_len   = cgs(ci)%len
          tmp_st%culv_mann  = cgs(ci)%mann
          tmp_st%culv_ke    = cgs(ci)%ke
          tmp_st%culv_kx    = cgs(ci)%kx
          tmp_st%culv_z_us  = cgs(ci)%z_us
          tmp_st%culv_z_ds  = cgs(ci)%z_ds
          tmp_st%flap_gates = cgs(ci)%flap_gates
          q_cell = q_cell + culvert_flow_sub(z_hw, z_sa, tmp_st, g, phi_u)
        end if
      end if
    end do
    if (.not. any_cg .and. ii == st%xs_us) then
      q_cell = q_cell + culvert_flow_sub(zv(ii), z_sa, st, g, phi_u)
    end if
  end function lateral_struct_cell_q

  subroutine read_gate_head_reference(structure, name, text, groups)
    integer, intent(in) :: structure
    character(len=*), intent(in) :: name, text
    type(gate_grp_t), intent(inout) :: groups(:)
    integer :: idx, reference
    logical :: valid
    call parse_i32_str(text, reference, valid)
    if (.not. valid) return
    if (reference /= 0 .and. reference /= 1) return
    do idx = 1, size(groups)
      if (groups(idx)%str_idx /= structure .or. .not. str_ieq(groups(idx)%name, name)) cycle
      if (groups(idx)%head_reference < 0) groups(idx)%head_reference = reference
      return
    end do
  end subroutine read_gate_head_reference

  subroutine load_geom_struct_extras(geom_path, nst, st_riv, st_rch, st_rs, strs, ncg, cgs, ngg, ggs)
    !! Parse optional .gNN physical parameters not stored in HDF5 Attributes:
    !! (1) Inline Weir Ogee crest flags (Is_Ogee, SpillHt, DesHd)
    !! (2) Lateral Weir Culvert centerline stations (LW Culv -> next line US/DS station)
    character(len=*), intent(in) :: geom_path
    integer, intent(in) :: nst, ncg, ngg
    character(len=*), intent(in) :: st_riv(:), st_rch(:), st_rs(:)
    type(struct_conn_t), intent(inout) :: strs(:)
    type(culv_grp_t), intent(inout) :: cgs(:)
    type(gate_grp_t), intent(inout) :: ggs(:)

    logical :: ex, ok, ok2
    integer :: iu, ios, nf, cur_st, cur_type, cg_seen, ci, i, is_og_i
    character(len=512) :: line, rhs, next_line
    character(len=64) :: fields(24)
    character(len=32) :: cur_riv, cur_rch, cur_rs
    real(real64) :: rs_cur, rs_i, sp_ht, des_hd, sta_val

    if (len_trim(geom_path) == 0 .or. nst <= 0) return
    inquire(file=trim(geom_path), exist=ex)
    if (.not. ex) return
    open(newunit=iu, file=trim(geom_path), status='old', action='read', iostat=ios)
    if (ios /= 0) return

    cur_riv = ' '; cur_rch = ' '; cur_rs = ' '
    cur_st = 0; cur_type = 0; cg_seen = 0
    do
      read(iu, '(A)', iostat=ios) line
      if (ios /= 0) exit
      if (index(line, 'River Reach=') == 1) then
        call parse_eq_val(line, rhs)
        call parse_comma_fields(rhs, 16, fields, nf)
        cur_riv = ' '; cur_rch = ' '; cur_rs = ' '; cur_st = 0; cur_type = 0
        if (nf >= 1) cur_riv = trim(fields(1))
        if (nf >= 2) cur_rch = trim(fields(2))
      else if (index(line, 'Type RM Length L Ch R =') == 1) then
        call parse_eq_val(line, rhs)
        call parse_comma_fields(rhs, 16, fields, nf)
        cur_st = 0; cur_type = 0; cg_seen = 0; cur_rs = ' '
        if (nf >= 2) then
          call parse_i32_str(fields(1), cur_type, ok)
          cur_rs = trim(fields(2))
          if (ok .and. (cur_type == 5 .or. cur_type == 6)) then
            call parse_rs_f64(cur_rs, rs_cur, ok)
            do i = 1, nst
              if (trim(adjustl(st_riv(i))) /= trim(adjustl(cur_riv))) cycle
              if (len_trim(st_rch(i)) > 0 .and. trim(adjustl(st_rch(i))) /= trim(adjustl(cur_rch))) cycle
              call parse_rs_f64(st_rs(i), rs_i, ok2)
              if ((ok .and. ok2 .and. abs(rs_cur - rs_i) < 1.0d-4) .or. &
                  trim(adjustl(st_rs(i))) == trim(adjustl(cur_rs))) then
                cur_st = i
                exit
              end if
            end do
          end if
        end if
      else if (cur_st > 0 .and. cur_type == 5 .and. index(line, 'IW Dist,WD,Coef') == 1) then
        read(iu, '(A)', iostat=ios) next_line
        if (ios /= 0) exit
        call parse_comma_fields(next_line, 16, fields, nf)
        if (nf >= 9) then
          call parse_i32_str(fields(7), is_og_i, ok)
          if (ok .and. is_og_i /= 0) then
            strs(cur_st)%is_ogee = .true.
            call parse_f64_str(fields(8), sp_ht, ok2)
            if (ok2 .and. sp_ht > 0.0d0) strs(cur_st)%ogee_p = sp_ht
            call parse_f64_str(fields(9), des_hd, ok2)
            if (ok2 .and. des_hd > 0.0d0) strs(cur_st)%ogee_hd = des_hd
          end if
        end if
      else if (cur_st > 0 .and. cur_type == 5 .and. index(line, 'IW Gate Name') == 1) then
        read(iu, '(A)', iostat=ios) next_line
        if (ios /= 0) exit
        call parse_comma_fields(next_line, size(fields), fields, nf)
        if (nf >= 17) call read_gate_head_reference(cur_st, fields(1), fields(17), ggs)
        if (nf < 13) cycle
        call parse_i32_str(fields(11), is_og_i, ok)
        if (.not. ok .or. is_og_i == 0) cycle
        do i = 1, ngg
          if (ggs(i)%str_idx /= cur_st .or. .not. str_ieq(ggs(i)%name, fields(1))) cycle
          ggs(i)%ogee_sill = .true.
          ! A supplied WCoef already defines free overflow. In this case
          ! the crest shape affects only the reduction for tailwater.
          if (len_trim(fields(10)) == 0) then
            call parse_f64_str(fields(13), des_hd, ok)
            if (ok .and. des_hd > 0.0d0) ggs(i)%sill_design_head = des_hd
          end if
          exit
        end do
      else if (cur_st > 0 .and. cur_type == 6 .and. index(line, 'LW Gate Name') == 1) then
        read(iu, '(A)', iostat=ios) next_line
        if (ios /= 0) exit
        call parse_comma_fields(next_line, size(fields), fields, nf)
        if (nf >= 17) call read_gate_head_reference(cur_st, fields(1), fields(17), ggs)
        if (nf < 14) cycle
        do i = 1, ngg
          if (ggs(i)%str_idx /= cur_st .or. .not. str_ieq(ggs(i)%name, fields(1))) cycle
          call parse_i32_str(fields(14), ci, ok)
          if (.not. ok .or. ci /= ggs(i)%openings .or. ci < 1) exit
          if (allocated(ggs(i)%centers)) deallocate(ggs(i)%centers)
          allocate(ggs(i)%centers(ci))
          read(iu, '(10F8.0)', iostat=ios) ggs(i)%centers
          if (ios /= 0) deallocate(ggs(i)%centers)
          exit
        end do
      else if (cur_st > 0 .and. cur_type == 6 .and. index(line, 'LW Culv=') == 1) then
        read(iu, '(A)', iostat=ios) next_line
        if (ios /= 0) exit
        cg_seen = cg_seen + 1
        read(next_line, *, iostat=ios) sta_val
        if (ios == 0 .and. sta_val >= 0.0d0) then
          i = 0
          do ci = 1, ncg
            if (cgs(ci)%str_idx == cur_st) then
              i = i + 1
              if (i == cg_seen) then
                cgs(ci)%sta = sta_val
                exit
              end if
            end if
          end do
        end if
      end if
    end do
    close(iu)
  end subroutine load_geom_struct_extras

  subroutine parse_rs_f64(rs_str, val, ok)
    character(len=*), intent(in) :: rs_str
    real(real64), intent(out) :: val
    logical, intent(out) :: ok
    character(len=32) :: s
    integer :: i, l
    s = adjustl(rs_str)
    l = len_trim(s)
    do i = 1, l
      if ((s(i:i) < '0' .or. s(i:i) > '9') .and. s(i:i) /= '.' .and. s(i:i) /= '-' .and. s(i:i) /= '+') then
        s(i:l) = ' '
        exit
      end if
    end do
    call parse_f64_str(s, val, ok)
  end subroutine parse_rs_f64

  integer function node_to_xs(node_id, params, nxs)
    integer, intent(in) :: node_id, nxs
    type(sim_params_t), intent(in) :: params
    integer :: k, lim
    node_to_xs = 0
    if (node_id <= 0) return
    lim = min(nxs, params%n_hyd_locs)
    do k = 1, lim
      if (params%hyd_locs(k) == node_id) then
        node_to_xs = k
        return
      end if
    end do
    if (params%n_hyd_locs == 0 .and. node_id <= nxs) node_to_xs = node_id
  end function node_to_xs

  subroutine build_junction_groups(nreach, iustyp, idstyp, irucon, irdcon, end_us, end_ds, njunc)
    integer, intent(in) :: nreach
    integer(c_int32_t), intent(in) :: iustyp(nreach), idstyp(nreach), irucon(5, nreach), irdcon(5, nreach)
    type(reach_end_t), intent(out) :: end_us(nreach), end_ds(nreach)
    integer, intent(out) :: njunc

    ! Union-find over 2*nreach ends (nodes 1..nreach = US ends, nreach+1..2*nreach = DS ends)
    integer :: parent(2*nreach), r, k, ro, u, v, jid, gid_map(2*nreach)
    logical :: has_anchor(2*nreach)

    do r = 1, nreach
      end_us(r)%junc_id = 0
      end_us(r)%is_junc_anchor = .false.
      end_ds(r)%junc_id = 0
      end_ds(r)%is_junc_anchor = .false.
    end do
    do u = 1, 2*nreach
      parent(u) = u
    end do

    do r = 1, nreach
      if (iustyp(r) /= 0) then
        do k = 1, 5
          ro = irucon(k, r)
          if (ro >= 1 .and. ro <= nreach) then
            ! r's US connects to ro's DS (or ro's US if split-branch sibling with same irucon)
            if (idstyp(ro) /= 0) call uf_union(r, nreach + ro)
          end if
        end do
      end if
      if (idstyp(r) /= 0) then
        do k = 1, 5
          ro = irdcon(k, r)
          if (ro >= 1 .and. ro <= nreach) then
            if (iustyp(ro) /= 0) call uf_union(nreach + r, ro)
          end if
        end do
      end if
    end do

    njunc = 0
    gid_map = 0
    has_anchor = .false.

    do r = 1, nreach
      if (iustyp(r) == 0) then
        end_us(r)%junc_id = 0
      else if (irucon(1, r) < 0) then
        end_us(r)%junc_id = irucon(1, r)  ! -sa_idx
      else
        v = uf_find(r)
        if (gid_map(v) == 0) then
          njunc = njunc + 1
          gid_map(v) = njunc
        end if
        jid = gid_map(v)
        end_us(r)%junc_id = jid
        if (.not. has_anchor(jid)) then
          has_anchor(jid) = .true.
          end_us(r)%is_junc_anchor = .true.
        end if
      end if

      if (idstyp(r) == 0) then
        end_ds(r)%junc_id = 0
      else if (irdcon(1, r) < 0) then
        end_ds(r)%junc_id = irdcon(1, r)
      else
        v = uf_find(nreach + r)
        if (gid_map(v) == 0) then
          njunc = njunc + 1
          gid_map(v) = njunc
        end if
        jid = gid_map(v)
        end_ds(r)%junc_id = jid
        if (.not. has_anchor(jid)) then
          has_anchor(jid) = .true.
          end_ds(r)%is_junc_anchor = .true.
        end if
      end if
    end do

  contains

    recursive integer function uf_find(x) result(res)
      integer, intent(in) :: x
      if (parent(x) == x) then
        res = x
      else
        parent(x) = uf_find(parent(x))
        res = parent(x)
      end if
    end function uf_find

    subroutine uf_union(a, b)
      integer, intent(in) :: a, b
      integer :: ra, rb
      ra = uf_find(a); rb = uf_find(b)
      if (ra /= rb) parent(rb) = ra
    end subroutine uf_union

  end subroutine build_junction_groups

  !> Integrate LOB / Channel / ROB hydraulic properties directly from XS Station-Elevation
  !> and Manning's n points at arbitrary elevation z (supports positive and negative datums).
  subroutine compute_xs_props_from_se(npts, sta, elev, nm, m_sta, m_n, lb, rb, phi_u, z, &
                                      alob, ach, arob, klob, kch, krob, topw, beta)
    integer, intent(in) :: npts, nm
    real(real64), intent(in) :: sta(npts), elev(npts), m_sta(max(1,nm)), m_n(max(1,nm))
    real(real64), intent(in) :: lb, rb, phi_u, z
    real(real64), intent(out) :: alob, ach, arob, klob, kch, krob, topw, beta
    integer :: i, im, zone
    real(real64) :: x1, y1, x2, y2, xa, ya, xb, yb, f, dx, dy, da, dp, xm
    real(real64) :: plob, pch, prob, r_l, r_c, r_r, a_tot, k_tot, num_b
    real(real64) :: n_lob, n_ch, n_rob

    alob = 0.0d0; ach = 0.0d0; arob = 0.0d0
    plob = 0.0d0; pch = 0.0d0; prob = 0.0d0
    topw = 0.0d0
    klob = 0.0d0; kch = 0.0d0; krob = 0.0d0
    beta = 1.0d0
    if (npts < 2) return

    n_lob = 0.04d0; n_ch = 0.035d0; n_rob = 0.04d0
    if (nm >= 1) then
      n_lob = max(0.005d0, m_n(1))
      n_ch  = max(0.005d0, m_n(1))
      n_rob = max(0.005d0, m_n(nm))
      do im = 1, nm
        if (m_sta(im) <= lb + 1.0d-4) n_lob = max(0.005d0, m_n(im))
        if (m_sta(im) >= lb - 1.0d-4 .and. m_sta(im) < rb - 1.0d-4) n_ch = max(0.005d0, m_n(im))
        if (m_sta(im) >= rb - 1.0d-4) then
          n_rob = max(0.005d0, m_n(im))
          exit
        end if
      end do
    end if

    do i = 1, npts - 1
      x1 = sta(i);   y1 = elev(i)
      x2 = sta(i+1); y2 = elev(i+1)
      ! A vertical wall contributes wetted perimeter but no area or top width.
      if (x2 < x1) cycle
      if (y1 >= z .and. y2 >= z) cycle
      if (y1 < z .and. y2 < z) then
        xa = x1; ya = y1; xb = x2; yb = y2
      else if (y1 < z .and. y2 >= z) then
        f = (z - y1) / max(1.0d-12, y2 - y1)
        xa = x1; ya = y1; xb = x1 + f * (x2 - x1); yb = z
      else
        f = (z - y2) / max(1.0d-12, y1 - y2)
        xa = x2 - f * (x2 - x1); ya = z; xb = x2; yb = y2
      end if
      dx = xb - xa
      dy = yb - ya
      da = 0.5d0 * ((z - ya) + (z - yb)) * dx
      dp = hypot(dx, dy)
      xm = 0.5d0 * (xa + xb)
      topw = topw + dx
      if (xm < lb) then
        zone = 1
      else if (xm > rb) then
        zone = 3
      else
        zone = 2
      end if
      if (zone == 1) then
        alob = alob + da; plob = plob + dp
      else if (zone == 2) then
        ach = ach + da; pch = pch + dp
      else
        arob = arob + da; prob = prob + dp
      end if
    end do

    if (alob > 1.0d-6 .and. plob > 1.0d-6) then
      r_l = alob / plob
      klob = (phi_u / n_lob) * alob * (r_l ** (2.0d0 / 3.0d0))
    end if
    if (ach > 1.0d-6 .and. pch > 1.0d-6) then
      r_c = ach / pch
      kch = (phi_u / n_ch) * ach * (r_c ** (2.0d0 / 3.0d0))
    end if
    if (arob > 1.0d-6 .and. prob > 1.0d-6) then
      r_r = arob / prob
      krob = (phi_u / n_rob) * arob * (r_r ** (2.0d0 / 3.0d0))
    end if

    a_tot = alob + ach + arob
    k_tot = klob + kch + krob
    if (a_tot > 1.0d-6 .and. k_tot > 1.0d-6) then
      num_b = 0.0d0
      if (alob > 1.0d-6) num_b = num_b + (klob * klob) / alob
      if (ach  > 1.0d-6) num_b = num_b + (kch  * kch ) / ach
      if (arob > 1.0d-6) num_b = num_b + (krob * krob) / arob
      beta = max(1.0d0, min(3.0d0, a_tot * num_b / (k_tot * k_tot)))
    end if
  end subroutine compute_xs_props_from_se

  !> Reconstruct proper 41-point hydraulic property tables from Station-Elevation geometry
  !> for any cross section whose preprocessed XSEC Value table was truncated (e.g. n_pts <= 2).
  subroutine rebuild_truncated_htabs(fid, nxs, geom_of_ics, phi_u, xs, xsec_val, ntot_xval)
    integer(c_int32_t), intent(in) :: fid
    integer, intent(in) :: nxs
    integer(c_int32_t), intent(in) :: geom_of_ics(nxs)
    real(real64), intent(in) :: phi_u
    type(xs_geom_t), intent(inout) :: xs(nxs)
    real(real64), allocatable, intent(inout) :: xsec_val(:, :)
    integer, intent(inout) :: ntot_xval

    integer, parameter :: NP_BUILD = 41
    integer(c_int32_t) :: ndims, d0, d1, rc, nse_tot, nm_tot
    integer(c_int32_t), allocatable :: se_info(:, :), mn_info(:, :)
    real(c_float), allocatable :: se_val_f32(:, :), mn_val_f32(:, :), lb_f32(:), rb_f32(:)
    real(real64), allocatable :: new_xval(:, :), sta_buf(:), el_buf(:), ms_buf(:), mn_buf(:)
    logical :: need_rebuild(nxs)
    integer :: i, g_idx, n_need, cur_row, s0, ns, m0, nm, k
    real(real64) :: z_lo, z_hi, z_k, lb, rb, al, ac, ar, kl, kc, kr, tw, bt

    need_rebuild = .false.
    n_need = 0
    do i = 1, nxs
      if (xs(i)%n_pts <= 2 .or. (xs(i)%n_pts < 5 .and. (xs(i)%z_max - xs(i)%z_min) < 2.0d0)) then
        need_rebuild(i) = .true.
        n_need = n_need + 1
      end if
    end do
    if (n_need == 0) return

    rc = h5_dims(fid, 'Geometry/Cross Sections/Station Elevation Info', ndims, d0, d1)
    if (rc /= 0 .or. d0 < nxs .or. d1 < 2) return
    allocate(se_info(d1, d0))
    rc = h5_read_i32(fid, 'Geometry/Cross Sections/Station Elevation Info', se_info, d0 * d1)
    if (rc <= 0) then; deallocate(se_info); return; end if

    rc = h5_dims(fid, 'Geometry/Cross Sections/Station Elevation Values', ndims, d0, d1)
    if (rc /= 0 .or. d0 <= 0 .or. d1 < 2) then; deallocate(se_info); return; end if
    nse_tot = d0
    allocate(se_val_f32(d1, nse_tot))
    rc = h5_read_f32(fid, 'Geometry/Cross Sections/Station Elevation Values', se_val_f32, d0 * d1)
    if (rc <= 0) then; deallocate(se_info, se_val_f32); return; end if

    rc = h5_dims(fid, "Geometry/Cross Sections/Manning's n Info", ndims, d0, d1)
    if (rc == 0 .and. d0 >= nxs .and. d1 >= 2) then
      allocate(mn_info(d1, d0))
      rc = h5_read_i32(fid, "Geometry/Cross Sections/Manning's n Info", mn_info, d0 * d1)
    else
      allocate(mn_info(2, nxs)); mn_info = 0
    end if

    rc = h5_dims(fid, "Geometry/Cross Sections/Manning's n Values", ndims, d0, d1)
    if (rc == 0 .and. d0 > 0 .and. d1 >= 2) then
      nm_tot = d0
      allocate(mn_val_f32(d1, nm_tot))
      rc = h5_read_f32(fid, "Geometry/Cross Sections/Manning's n Values", mn_val_f32, d0 * d1)
    else
      nm_tot = 1
      allocate(mn_val_f32(2, 1)); mn_val_f32 = 0.035_c_float
    end if

    allocate(lb_f32(nxs), rb_f32(nxs))
    rc = un_h5_read_xs_banks(fid, nxs, lb_f32, rb_f32)

    ! Count how many actually have wider station-elevation span than truncated HTAB
    n_need = 0
    do i = 1, nxs
      if (.not. need_rebuild(i)) cycle
      g_idx = geom_of_ics(i)
      if (g_idx < 1 .or. g_idx > nxs) g_idx = i
      s0 = se_info(1, g_idx) + 1
      ns = se_info(2, g_idx)
      if (ns < 2 .or. s0 < 1 .or. s0 + ns - 1 > nse_tot) then
        need_rebuild(i) = .false.
        cycle
      end if
      z_hi = dble(maxval(se_val_f32(2, s0:s0+ns-1)))
      if (xs(i)%n_pts > 0 .and. z_hi <= xs(i)%z_max + 1.0d0) then
        need_rebuild(i) = .false.
        cycle
      end if
      n_need = n_need + 1
    end do

    if (n_need > 0) then
      allocate(new_xval(23, ntot_xval + n_need * NP_BUILD))
      new_xval(:, 1:ntot_xval) = xsec_val(:, 1:ntot_xval)
      new_xval(:, ntot_xval+1:) = 0.0d0
      cur_row = ntot_xval

      do i = 1, nxs
        if (.not. need_rebuild(i)) cycle
        g_idx = geom_of_ics(i)
        if (g_idx < 1 .or. g_idx > nxs) g_idx = i
        s0 = se_info(1, g_idx) + 1
        ns = se_info(2, g_idx)
        allocate(sta_buf(ns), el_buf(ns))
        sta_buf = dble(se_val_f32(1, s0:s0+ns-1))
        el_buf  = dble(se_val_f32(2, s0:s0+ns-1))
        z_lo = minval(el_buf)
        z_hi = maxval(el_buf)

        m0 = mn_info(1, g_idx) + 1
        nm = mn_info(2, g_idx)
        if (nm >= 1 .and. m0 >= 1 .and. m0 + nm - 1 <= nm_tot) then
          allocate(ms_buf(nm), mn_buf(nm))
          ms_buf = dble(mn_val_f32(1, m0:m0+nm-1))
          mn_buf = dble(mn_val_f32(2, m0:m0+nm-1))
        else
          nm = 1
          allocate(ms_buf(1), mn_buf(1))
          ms_buf(1) = sta_buf(1); mn_buf(1) = 0.035d0
        end if

        if (lb_f32(g_idx) == lb_f32(g_idx) .and. rb_f32(g_idx) == rb_f32(g_idx) .and. rb_f32(g_idx) > lb_f32(g_idx)) then
          lb = dble(lb_f32(g_idx))
          rb = dble(rb_f32(g_idx))
        else
          lb = sta_buf(1) - 1.0d0
          rb = sta_buf(ns) + 1.0d0
        end if

        xs(i)%i_start = cur_row + 1
        xs(i)%n_pts   = NP_BUILD
        xs(i)%z_min   = z_lo
        xs(i)%z_max   = z_hi
        do k = 1, NP_BUILD
          cur_row = cur_row + 1
          ! Concentrate points near bed (quadratic spacing) for high low-flow accuracy
          z_k = z_lo + (z_hi - z_lo) * (0.35d0 * dble(k - 1) / dble(NP_BUILD - 1) + &
                0.65d0 * ((dble(k - 1) / dble(NP_BUILD - 1)) ** 2))
          call compute_xs_props_from_se(ns, sta_buf, el_buf, nm, ms_buf, mn_buf, lb, rb, phi_u, z_k, &
                                        al, ac, ar, kl, kc, kr, tw, bt)
          new_xval(1,  cur_row) = z_k
          new_xval(2,  cur_row) = al
          new_xval(3,  cur_row) = ac
          new_xval(4,  cur_row) = ar
          new_xval(5,  cur_row) = al
          new_xval(6,  cur_row) = ac
          new_xval(7,  cur_row) = ar
          new_xval(8,  cur_row) = kl
          new_xval(9,  cur_row) = kc
          new_xval(10, cur_row) = kr
          new_xval(17, cur_row) = tw
          new_xval(23, cur_row) = bt
        end do
        deallocate(sta_buf, el_buf, ms_buf, mn_buf)
      end do

      call move_alloc(new_xval, xsec_val)
      ntot_xval = cur_row
    end if

    deallocate(se_info, se_val_f32, mn_info, mn_val_f32, lb_f32, rb_f32)
  end subroutine rebuild_truncated_htabs

  !> Evaluate Modified Puls stage Z(Q) from a cross section's (Q, Z) rating curve.
  pure real(real64) function eval_modpuls_z(mp, q_in) result(z_out)
    type(modpuls_rc_t), intent(in) :: mp
    real(real64), intent(in) :: q_in
    integer :: i, np
    real(real64) :: qv, w, slp
    np = mp%n_pts
    if (np <= 0) then
      z_out = 0.0d0; return
    end if
    if (np == 1) then
      z_out = mp%z_pts(1); return
    end if
    qv = max(0.0d0, q_in)
    if (qv <= mp%q_pts(1)) then
      slp = (mp%z_pts(2) - mp%z_pts(1)) / max(1.0d-6, mp%q_pts(2) - mp%q_pts(1))
      z_out = mp%z_pts(1) + slp * (qv - mp%q_pts(1))
      return
    end if
    if (qv >= mp%q_pts(np)) then
      slp = (mp%z_pts(np) - mp%z_pts(np - 1)) / max(1.0d-6, mp%q_pts(np) - mp%q_pts(np - 1))
      z_out = mp%z_pts(np) + slp * (qv - mp%q_pts(np))
      return
    end if
    do i = 1, np - 1
      if (qv <= mp%q_pts(i + 1)) then
        w = (qv - mp%q_pts(i)) / max(1.0d-9, mp%q_pts(i + 1) - mp%q_pts(i))
        z_out = (1.0d0 - w) * mp%z_pts(i) + w * mp%z_pts(i + 1)
        return
      end if
    end do
    z_out = mp%z_pts(np)
  end function eval_modpuls_z

  ! Only the single open-air overflow group with a hinge control has
  ! a known starting position. Other gate types retain their pool solution.
  pure real(real64) function overflow_limit(groups, structure, dam) result(limit)
    type(gate_grp_t), intent(in) :: groups(:)
    type(nav_dam_t), intent(in) :: dam
    integer, intent(in) :: structure
    integer :: gi
    limit = 0.0d0
    if (structure <= 0 .or. .not. dam%has_hp_cp .or. dam%hinge_xs <= 0) return
    if (dam%has_max_cp .or. dam%has_min_cp) return
    if (count(groups%str_idx == structure) /= 1) return
    do gi = 1, size(groups)
      if (groups(gi)%str_idx /= structure .or. groups(gi)%method /= 3) cycle
      limit = groups(gi)%height
      if (dam%max_open > 0.0d0) limit = min(limit, dam%max_open)
    end do
  end function overflow_limit

  subroutine advance_overflow(dam, motion, dt, measured, continuing)
    type(nav_dam_t), intent(inout) :: dam
    type(overflow_motion_t), intent(inout) :: motion
    real(real64), intent(in) :: dt, measured
    logical, intent(in) :: continuing
    real(real64) :: delta
    motion%requested = min(motion%limit, max(dam%min_open, motion%requested))
    delta = motion%requested - dam%cur_open
    ! The upstream head changes during travel. Stop at the discharge
    ! crossing until the next control decision, without reversing mid-move.
    if (continuing) then
      if ((delta < 0.0d0 .and. measured <= motion%discharge) .or. &
          (delta > 0.0d0 .and. measured >= motion%discharge)) motion%requested = dam%cur_open
    end if
    dam%cur_open = max(dam%cur_open - dam%close_rate * dt / 60.0d0, &
                       min(dam%cur_open + dam%open_rate * dt / 60.0d0, motion%requested))
  end subroutine advance_overflow

  !> Solve Navigation Dam gate opening b_open in [0, h_max] to pass q_target at upstream pool z_target.
  ! Navigation dam flow factors, ordered from open-river to closed-gate level.
  real(real64) function navigation_flow(level, targets, current, monitor) result(flow)
    real(real64), intent(in) :: level, targets(15), current, monitor
    real(real64) :: weight
    flow = max(0.0d0, 0.5d0 * (current + monitor))
    if (level >= targets(1)) then
      flow = huge(flow)
    else if (level > targets(2)) then
      weight = (level - targets(2)) / (targets(1) - targets(2))
      flow = flow * targets(11)
      flow = flow + weight**2 * max(0.0d0, targets(10) - flow)
    else if (level > targets(3)) then
      flow = flow * targets(11)
    else if (level > targets(4)) then
      flow = flow * targets(12)
    else if (level <= targets(9)) then
      flow = 0.0d0
    else if (level < targets(8)) then
      weight = (targets(8) - level) / (targets(8) - targets(9))
      flow = flow * targets(13)
      flow = flow - weight**2 * max(0.0d0, flow - targets(15))
    else if (level < targets(7)) then
      flow = flow * targets(13)
    else if (level < targets(6)) then
      flow = flow * targets(14)
    end if
  end function navigation_flow

  real(real64) function navigation_head(level, flow, limits) result(head)
    real(real64), intent(in) :: level, flow, limits(:,:)
    real(real64) :: bounds(2), fraction, span
    integer :: k
    bounds = limits(2:3,1)
    do k = 2, size(limits, 2)
      span = limits(1,k) - limits(1,k-1)
      if (span <= 0.0d0) cycle
      fraction = max(0.0d0, min(1.0d0, (flow - limits(1,k-1)) / span))
      bounds = (1.0d0 - fraction) * limits(2:3,k-1) + fraction * limits(2:3,k)
      if (flow <= limits(1,k)) exit
    end do
    head = min(bounds(1), max(bounds(2), level))
  end function navigation_head

  ! A navigation setting is the sum of the openings in gate-group order.
  ! Open the next group only after the preceding one has reached its limit.
  subroutine set_navigation_opening(groups, count, structure, setting, first_limit)
    type(gate_grp_t), intent(inout) :: groups(:)
    integer, intent(in) :: count, structure
    real(real64), intent(in) :: setting, first_limit
    real(real64) :: remaining, limit
    integer :: gi
    logical :: first
    first = .true.
    remaining = setting
    do gi = 1, count
      if (groups(gi)%str_idx /= structure) cycle
      limit = groups(gi)%height
      if (first .and. first_limit > 0.0d0) limit = min(limit, first_limit)
      groups(gi)%use_ctrl_open = .true.
      groups(gi)%ctrl_open = min(limit, max(0.0d0, remaining))
      remaining = remaining - groups(gi)%ctrl_open
      first = .false.
    end do
  end subroutine set_navigation_opening

  real(real64) function solve_navdam_opening(st, str_i, z_target, z_ds, q_target, xs_u, xs_d, xval, &
       prof_sta, prof_elev, ggs_in, ngg, cgs, ncg, bcs, t_curr, g, phi_u, h_cap) result(b_sol)
    type(struct_conn_t), intent(in) :: st
    integer, intent(in) :: str_i, ngg, ncg
    real(real64), intent(in) :: z_target, z_ds, q_target, xval(:, :), prof_sta(:), prof_elev(:), t_curr, g, phi_u, h_cap
    type(xs_geom_t), intent(in) :: xs_u, xs_d
    type(gate_grp_t), intent(in) :: ggs_in(:)
    type(culv_grp_t), intent(in) :: cgs(:)
    type(hydro_bc_t), intent(in) :: bcs(MAX_BC)

    type(gate_grp_t), allocatable :: ggs_tmp(:)
    integer :: gi, it
    real(real64) :: h_max, b_lo, b_hi, b_mid, q0, q1, qm

    b_sol = 0.0d0
    if (ngg <= 0) return
    allocate(ggs_tmp(ngg))
    ggs_tmp = ggs_in(1:ngg)
    h_max = 0.0d0
    do gi = 1, ngg
      if (ggs_tmp(gi)%str_idx /= str_i) cycle
      if (h_max == 0.0d0 .and. h_cap > 0.0d0) then
        h_max = min(h_cap, ggs_tmp(gi)%height)
      else
        h_max = h_max + ggs_tmp(gi)%height
      end if
    end do
    if (h_max <= 1.0d-6) return
    call set_navigation_opening(ggs_tmp, ngg, str_i, 0.0d0, h_cap)
    q0 = inline_struct_q(st, z_target, z_ds, xs_u, xs_d, xval, prof_sta, prof_elev, ggs_tmp, ngg, cgs, ncg, str_i, bcs, t_curr, g, phi_u)
    if (q0 >= q_target) then
      b_sol = 0.0d0; deallocate(ggs_tmp); return
    end if

    call set_navigation_opening(ggs_tmp, ngg, str_i, h_max, h_cap)
    q1 = inline_struct_q(st, z_target, z_ds, xs_u, xs_d, xval, prof_sta, prof_elev, ggs_tmp, ngg, cgs, ncg, str_i, bcs, t_curr, g, phi_u)
    if (q1 <= q_target) then
      b_sol = h_max; deallocate(ggs_tmp); return
    end if

    b_lo = 0.0d0; b_hi = h_max
    do it = 1, 32
      b_mid = 0.5d0 * (b_lo + b_hi)
      call set_navigation_opening(ggs_tmp, ngg, str_i, b_mid, h_cap)
      qm = inline_struct_q(st, z_target, z_ds, xs_u, xs_d, xval, prof_sta, prof_elev, ggs_tmp, ngg, cgs, ncg, str_i, bcs, t_curr, g, phi_u)
      if (qm < q_target) then
        b_lo = b_mid
      else
        b_hi = b_mid
      end if
    end do
    b_sol = 0.5d0 * (b_lo + b_hi)
    deallocate(ggs_tmp)
  end function solve_navdam_opening

  !> Evaluate total 1D pump station discharge from currently active pumps using its HQ curve.
  pure real(real64) function eval_pump_1d_q(ps, z_from, z_to) result(q_tot)
    type(pump_sta_1d_t), intent(in) :: ps
    real(real64), intent(in) :: z_from, z_to
    integer :: p, k, n_on
    real(real64) :: dh, q_one, w
    q_tot = 0.0d0
    if (ps%n_pumps <= 0 .or. ps%n_hq <= 0) return
    n_on = 0
    do p = 1, ps%n_pumps
      if (ps%is_on(p)) n_on = n_on + 1
    end do
    if (n_on == 0) return
    dh = max(0.0d0, z_to - z_from)
    if (ps%n_hq == 1) then
      q_one = max(0.0d0, ps%hq_flow(1))
    else if (dh <= ps%hq_head(1)) then
      q_one = max(0.0d0, ps%hq_flow(1))
    else if (dh >= ps%hq_head(ps%n_hq)) then
      q_one = max(0.0d0, ps%hq_flow(ps%n_hq))
    else
      q_one = 0.0d0
      do k = 1, ps%n_hq - 1
        if (dh <= ps%hq_head(k + 1)) then
          w = (dh - ps%hq_head(k)) / max(1.0d-9, ps%hq_head(k + 1) - ps%hq_head(k))
          q_one = max(0.0d0, (1.0d0 - w) * ps%hq_flow(k) + w * ps%hq_flow(k + 1))
          exit
        end if
      end do
    end if
    q_tot = dble(n_on) * q_one
  end function eval_pump_1d_q

  !> Evaluate HEC-RAS 1D Rule Operations (Gate rules & Pump rules) and update gate openings & pump states.
  subroutine eval_rules_and_pumps_1d(n_rs, rsets, n_rg, rgates, n_ps, pumps, nxs, z_curr, q_curr, &
                                     ggs, ngg, start_jdn, t_curr, dt, is_init, concentration)
    integer, intent(in) :: n_rs, n_rg, n_ps, nxs, ngg
    type(rule_set_t), intent(in) :: rsets(:)
    type(rule_gate_t), intent(inout) :: rgates(:)
    type(pump_sta_1d_t), intent(inout) :: pumps(:)
    real(real64), intent(in) :: z_curr(nxs), q_curr(nxs), start_jdn, t_curr, dt
    type(gate_grp_t), intent(inout) :: ggs(:)
    logical, intent(in) :: is_init
    real(real64), optional, intent(in) :: concentration(nxs)

    integer, parameter :: MAX_LV = 32
    character(len=32) :: vnames(MAX_LV)
    real(real64) :: vvals(MAX_LV)
    integer :: n_lv, rs_i, op_i, j, k, p, yy, mo, dd, hh, mm, ss
    integer :: sp, stack_active(16), stack_taken(16)
    logical :: cond1, cond2, cond_all, exec_now
    real(real64) :: val, lhs1, rhs1, lhs2, rhs2, max_dopen, max_dclose, delta, z_in

    if (is_init) then
      do j = 1, n_rg
        rgates(j)%cur_open    = max(rgates(j)%min_open, min(rgates(j)%max_open, rgates(j)%init_open))
        rgates(j)%target_open = rgates(j)%cur_open
        if (rgates(j)%gg_idx >= 1 .and. rgates(j)%gg_idx <= ngg) then
          ggs(rgates(j)%gg_idx)%use_ctrl_open = .true.
          ggs(rgates(j)%gg_idx)%ctrl_open     = rgates(j)%cur_open
        end if
      end do
      do j = 1, n_ps
        do p = 1, pumps(j)%n_pumps
          pumps(j)%is_on(p) = .false.
          pumps(j)%force_mode(p) = -1
        end do
      end do
      return
    end if

    ! Execute all rule sets in order (gate rules first so pump rules see updated target openings)
    do k = 1, 2
      do rs_i = 1, n_rs
        if (rsets(rs_i)%target_kind /= k) cycle
        n_lv = 0; vnames = ' '; vvals = 0.0d0
        sp = 0; stack_active = 1; stack_taken = 0
        do op_i = 1, rsets(rs_i)%n_ops
          exec_now = (sp == 0)
          if (sp > 0) exec_now = (stack_active(sp) == 1)

          select case (rsets(rs_i)%ops(op_i)%op_type)
          case (4) ! Branch: 0=If(1), 1=If(2), 2=ElseIf(1), 3=ElseIf(2), 4=Else, 5=EndIf
            select case (rsets(rs_i)%ops(op_i)%branch_type)
            case (0, 1)
              if (sp < 16) sp = sp + 1
              if (sp == 1 .or. stack_active(max(1, sp-1)) == 1) then
                cond_all = eval_branch_cond(rsets(rs_i)%ops(op_i))
                stack_active(sp) = merge(1, 0, cond_all)
                stack_taken(sp)  = merge(1, 0, cond_all)
              else
                stack_active(sp) = 0
                stack_taken(sp)  = 1
              end if
            case (2, 3)
              if (sp >= 1) then
                if (stack_taken(sp) == 0 .and. (sp == 1 .or. stack_active(max(1, sp-1)) == 1)) then
                  cond_all = eval_branch_cond(rsets(rs_i)%ops(op_i))
                  stack_active(sp) = merge(1, 0, cond_all)
                  if (cond_all) stack_taken(sp) = 1
                else
                  stack_active(sp) = 0
                end if
              end if
            case (4)
              if (sp >= 1) then
                if (stack_taken(sp) == 0 .and. (sp == 1 .or. stack_active(max(1, sp-1)) == 1)) then
                  stack_active(sp) = 1
                  stack_taken(sp)  = 1
                else
                  stack_active(sp) = 0
                end if
              end if
            case (5)
              if (sp >= 1) sp = sp - 1
            end select

          case (2) ! Get Simulation Variable
            if (.not. exec_now) cycle
            val = 0.0d0
            if (str_ieq(rsets(rs_i)%ops(op_i)%sim_group, 'Time')) then
              if (rsets(rs_i)%ops(op_i)%time_mode == 1) then
                call jdn_to_ymd(start_jdn + max(0.0d0, t_curr - dt) / 86400.0d0, yy, mo, dd, hh, mm, ss)
              else
                call jdn_to_ymd(start_jdn + t_curr / 86400.0d0, yy, mo, dd, hh, mm, ss)
              end if
              val = dble(hh)
            else if (str_ieq(rsets(rs_i)%ops(op_i)%sim_group, 'Cross Sections')) then
              j = rsets(rs_i)%ops(op_i)%ref_xs
              if (j >= 1 .and. j <= nxs) then
                if (str_ieq(rsets(rs_i)%ops(op_i)%sim_func, 'Sediment Concentration')) then
                  if (present(concentration)) val = concentration(j)
                else if (index(rsets(rs_i)%ops(op_i)%sim_func, 'Flow') > 0) then
                  val = q_curr(j)
                else
                  val = z_curr(j)
                end if
              end if
            else if (str_ieq(rsets(rs_i)%ops(op_i)%sim_group, 'Inline Structures') .or. &
                str_ieq(rsets(rs_i)%ops(op_i)%sim_group, 'Lateral Structures')) then
              do j = 1, n_rg
                associate (op => rsets(rs_i)%ops(op_i))
                  if (len_trim(op%ref_river) > 0 .and. .not. str_ieq(op%ref_river, rgates(j)%river)) cycle
                  if (len_trim(op%ref_reach) > 0 .and. .not. str_ieq(op%ref_reach, rgates(j)%reach)) cycle
                  if (len_trim(op%ref_rs) > 0 .and. .not. str_ieq(op%ref_rs, rgates(j)%rs)) cycle
                end associate
                if (str_ieq(rgates(j)%gate_name, rsets(rs_i)%ops(op_i)%gate_name)) then
                  if (index(rsets(rs_i)%ops(op_i)%sim_func, 'target') > 0) then
                    val = rgates(j)%target_open
                  else
                    val = rgates(j)%cur_open
                  end if
                  exit
                end if
              end do
            end if
            call set_lvar(rsets(rs_i)%ops(op_i)%var_name, val)

          case (5) ! Compute Local Variable
            if (.not. exec_now) cycle
            if (rsets(rs_i)%ops(op_i)%n_expr >= 1) then
              val = eval_rexpr(rsets(rs_i)%ops(op_i), 1)
              call set_lvar(rsets(rs_i)%ops(op_i)%var_name, val)
            end if

          case (3) ! Set Simulation Action
            if (.not. exec_now) cycle
            if (str_ieq(rsets(rs_i)%ops(op_i)%sim_group, 'Inline Structures') .or. &
                str_ieq(rsets(rs_i)%ops(op_i)%sim_group, 'Lateral Structures')) then
              if (rsets(rs_i)%ops(op_i)%n_expr >= 1) then
                val = eval_rexpr(rsets(rs_i)%ops(op_i), 1)
                do j = 1, n_rg
                  if (.not. str_ieq(rsets(rs_i)%river, rgates(j)%river)) cycle
                  if (.not. str_ieq(rsets(rs_i)%reach, rgates(j)%reach)) cycle
                  if (.not. str_ieq(rsets(rs_i)%rs, rgates(j)%rs)) cycle
                  if (str_ieq(rgates(j)%gate_name, rsets(rs_i)%ops(op_i)%gate_name) .or. &
                      len_trim(rsets(rs_i)%ops(op_i)%gate_name) == 0) then
                    rgates(j)%target_open = max(rgates(j)%min_open, min(rgates(j)%max_open, val))
                    exit
                  end if
                end do
              end if
            else if (str_ieq(rsets(rs_i)%ops(op_i)%sim_group, 'Pump Stations')) then
              j = rsets(rs_i)%pump_idx
              if (j >= 1 .and. j <= n_ps) then
                do p = 1, pumps(j)%n_pumps
                  if (str_ieq(pumps(j)%pump_names(p), rsets(rs_i)%ops(op_i)%pump_name)) then
                    if (str_ieq(rsets(rs_i)%ops(op_i)%sim_func, 'Turn Pump On')) then
                      pumps(j)%force_mode(p) = 1
                      pumps(j)%is_on(p) = .true.
                    else if (str_ieq(rsets(rs_i)%ops(op_i)%sim_func, 'Turn Pump Off')) then
                      pumps(j)%force_mode(p) = 0
                      pumps(j)%is_on(p) = .false.
                    else if (str_ieq(rsets(rs_i)%ops(op_i)%sim_func, 'WSEL On') .and. &
                             rsets(rs_i)%ops(op_i)%n_expr >= 1) then
                      pumps(j)%ws_on(p) = eval_rexpr(rsets(rs_i)%ops(op_i), 1)
                      pumps(j)%force_mode(p) = -1
                    else if (str_ieq(rsets(rs_i)%ops(op_i)%sim_func, 'WSEL Off') .and. &
                             rsets(rs_i)%ops(op_i)%n_expr >= 1) then
                      pumps(j)%ws_off(p) = eval_rexpr(rsets(rs_i)%ops(op_i), 1)
                      pumps(j)%force_mode(p) = -1
                    end if
                    exit
                  end if
                end do
              end if
            end if
          end select
        end do
      end do
    end do

    ! Apply gate opening/closing rate limits and sync to gate groups
    do j = 1, n_rg
      max_dopen  = rgates(j)%open_rate  * dt / 60.0d0
      max_dclose = rgates(j)%close_rate * dt / 60.0d0
      delta = rgates(j)%target_open - rgates(j)%cur_open
      if (delta > max_dopen) then
        rgates(j)%cur_open = rgates(j)%cur_open + max_dopen
      else if (delta < -max_dclose) then
        rgates(j)%cur_open = rgates(j)%cur_open - max_dclose
      else
        rgates(j)%cur_open = rgates(j)%target_open
      end if
      rgates(j)%cur_open = max(rgates(j)%min_open, min(rgates(j)%max_open, rgates(j)%cur_open))
      if (rgates(j)%gg_idx >= 1 .and. rgates(j)%gg_idx <= ngg) then
        ggs(rgates(j)%gg_idx)%use_ctrl_open = .true.
        ggs(rgates(j)%gg_idx)%ctrl_open     = rgates(j)%cur_open
      end if
    end do

    ! Update auto WSEL-controlled pumps (hysteresis on inlet XS WSE)
    do j = 1, n_ps
      if (pumps(j)%xs_from >= 1 .and. pumps(j)%xs_from <= nxs) then
        z_in = z_curr(pumps(j)%xs_from)
        do p = 1, pumps(j)%n_pumps
          if (pumps(j)%force_mode(p) == 1) then
            pumps(j)%is_on(p) = .true.
          else if (pumps(j)%force_mode(p) == 0) then
            pumps(j)%is_on(p) = .false.
          else
            if ((.not. pumps(j)%is_on(p)) .and. z_in >= pumps(j)%ws_on(p)) then
              pumps(j)%is_on(p) = .true.
            else if (pumps(j)%is_on(p) .and. z_in <= pumps(j)%ws_off(p)) then
              pumps(j)%is_on(p) = .false.
            end if
          end if
        end do
      end if
    end do

  contains

    subroutine set_lvar(nm, v)
      character(len=*), intent(in) :: nm
      real(real64), intent(in) :: v
      integer :: iv
      do iv = 1, n_lv
        if (str_ieq(vnames(iv), nm)) then
          vvals(iv) = v; return
        end if
      end do
      if (n_lv < MAX_LV) then
        n_lv = n_lv + 1
        vnames(n_lv) = trim(adjustl(nm))
        vvals(n_lv) = v
      end if
    end subroutine set_lvar

    real(real64) function get_lvar(nm)
      character(len=*), intent(in) :: nm
      integer :: iv
      get_lvar = 0.0d0
      do iv = 1, n_lv
        if (str_ieq(vnames(iv), nm)) then
          get_lvar = vvals(iv); return
        end if
      end do
    end function get_lvar

    real(real64) function eval_rexpr(op, idx)
      type(rule_op_t), intent(in) :: op
      integer, intent(in) :: idx
      if (idx < 1 .or. idx > op%n_expr) then
        eval_rexpr = 0.0d0; return
      end if
      if (len_trim(op%expr_var(idx)) > 0) then
        eval_rexpr = op%expr_coef(idx) * get_lvar(op%expr_var(idx)) + op%expr_const(idx)
      else
        eval_rexpr = op%expr_const(idx)
      end if
    end function eval_rexpr

    logical function eval_cmp(a, b, cmp_code)
      real(real64), intent(in) :: a, b
      integer, intent(in) :: cmp_code
      select case (cmp_code)
      case (1); eval_cmp = (a <  b)
      case (2); eval_cmp = (a <= b)
      case (3); eval_cmp = (a >  b)
      case (4); eval_cmp = (a >= b)
      case (5); eval_cmp = (abs(a - b) <= 1.0d-6)
      case (6); eval_cmp = (abs(a - b) >  1.0d-6)
      case default; eval_cmp = .false.
      end select
    end function eval_cmp

    logical function eval_branch_cond(op)
      type(rule_op_t), intent(in) :: op
      lhs1 = eval_rexpr(op, 1)
      rhs1 = eval_rexpr(op, 2)
      cond1 = eval_cmp(lhs1, rhs1, op%cmp1)
      if (op%branch_type == 1 .or. op%branch_type == 3) then
        lhs2 = eval_rexpr(op, 3)
        rhs2 = eval_rexpr(op, 4)
        cond2 = eval_cmp(lhs2, rhs2, op%cmp2)
        if (op%branch_or /= 0) then
          eval_branch_cond = (cond1 .or. cond2)
        else
          eval_branch_cond = (cond1 .and. cond2)
        end if
      else
        eval_branch_cond = cond1
      end if
    end function eval_branch_cond

  end subroutine eval_rules_and_pumps_1d

#ifdef RAS_WITH_SEDIMENT
  subroutine run_unet1d(fid, params, bcs, nbc, gws, ngw, ic_path, bco_path, err_flag, sed_cfg)
#else
  subroutine run_unet1d(fid, params, bcs, nbc, gws, ngw, ic_path, bco_path, err_flag)
#endif
    integer(c_int32_t), intent(in) :: fid
    type(sim_params_t), intent(in) :: params
    type(hydro_bc_t), intent(in) :: bcs(MAX_BC)
    integer, intent(in) :: nbc
    type(gw_link_t), intent(in) :: gws(MAX_GW)
    integer, intent(in) :: ngw
    character(len=*), intent(in) :: ic_path, bco_path
    integer, intent(out) :: err_flag
#ifdef RAS_WITH_SEDIMENT
    type(sed_sim_cfg_t), intent(inout) :: sed_cfg

    type(sed_1d_state_t) :: sed1d
    real(real64), allocatable :: xs_z_min_arr(:), xs_len_ch_arr(:), tw_init_arr(:)
    real(real64), allocatable :: area_s(:), ac_s(:), tw_s(:), conv_s(:), q_lat_div(:), z_bed_shift_arr(:)
    real(real64) :: q_g_lat, tail_stage
#endif

    integer(c_int32_t) :: ndims, d0, d1, rc
    integer :: nxs, nsa, nreach, nst, ntot_xval, ntot_ve, nunk, njunc
    integer :: i, j, k, r, it, step, n_steps, n_out, out_stride, out_idx, nw
    real(real64) :: dt, duration_sec, base_dt, output_dt, t_curr, theta_cur, warmup_ramp, wf, g, phi_u, max_dz, max_wse_err_global
    real(real64) :: dz, dq, area1, area2, k1, k2, tw1, tw2, ac1, ac2, bt1, bt2
    real(real64) :: sf2, q1, vol_start_1d, vol_end_1d
    real(real64) :: bw_al, bw_ac, bw_ar, bw_kl, bw_kc, bw_kr, bw_dx
    real(real64) :: bw_kl1, bw_kc1, bw_kr1, bw_hv1, bw_hv2, bw_he, bw_span_d
    real(real64) :: bw_alpha1, bw_alpha2
    integer :: bw_cc
    real(real64) :: vol_start_sa, vol_end_sa, flux_in_us, flux_out_ds, flux_gw, flux_lat
    real(real64) :: boundary_in, boundary_out, flux_diversion, step_volume
    real(real64) :: err_vol, err_pct, t_start_cpu, t_end_cpu

    character(len=16), allocatable :: xs_riv(:), xs_rch(:), xs_name(:)
    character(len=8),  allocatable :: xs_rs(:)
    real(c_float), allocatable :: f_ll(:), f_lc(:), f_lr(:), f_ct(:), f_ex(:), f_slgv(:)
    integer(c_int32_t), allocatable :: xsec_info(:, :), sa_ve_info(:, :), geom_of_ics(:)
    real(c_float), allocatable :: xsec_val_f32(:, :), ve_val_f32(:, :)
    real(real64), allocatable :: xsec_val(:, :), ve_val(:, :)

    integer(c_int32_t), allocatable :: icsu(:), icsd(:), iustyp(:), idstyp(:)
    integer(c_int32_t), allocatable :: irucon(:, :), irdcon(:, :)
    real(c_float), allocatable :: qsignu(:, :), qsignd(:, :)

    character(len=16), allocatable :: sa_names(:), sa_modes(:)
    real(c_float), allocatable :: sa_avg_a(:), sa_min_e(:)

    character(len=16), allocatable :: st_type(:), st_riv(:), st_rch(:), st_ut(:), st_us(:), st_dt(:), st_ds(:)
    character(len=8),  allocatable :: st_rs(:)
    character(len=64), allocatable :: st_group(:)
    real(c_float), allocatable :: st_wc(:), st_wm(:), st_ww(:), st_prof_z(:), st_prof_len(:), st_lwdist(:)
    integer(c_int32_t), allocatable :: st_cshape(:), st_cnbar(:), st_flap(:), st_ngg(:), st_lwspan(:)
    integer(c_int32_t), allocatable :: st_pstart(:), st_pcnt(:), pt_ibuf_idx(:), pt_ibuf_cnt(:)
    real(c_float), allocatable :: st_psta_f32(:), st_pel_f32(:), pt_fbuf_q(:), pt_fbuf_hw(:)
    real(real64), allocatable :: prof_sta(:), prof_elev(:)
    integer(c_int32_t) :: n_prof_tot, pt_nc_tmp, pt_nv_tmp, ngg, ncg, rc_aux
    integer, parameter :: MAX_GG = 128, MAX_CG = 256, MAX_PROF_PTS = 16384, MAX_PT_ROWS = 256, MAX_PT_VALS = 16384
    integer(c_int32_t) :: gg_str_id(MAX_GG), gg_openings(MAX_GG), gg_method(MAX_GG), gg_ref(MAX_GG)
    character(len=32) :: gg_names(MAX_GG)
    real(c_float) :: gg_w(MAX_GG), gg_h(MAX_GG), gg_inv(MAX_GG), gg_scd(MAX_GG), gg_rcd(MAX_GG)
    real(c_float) :: gg_ocd(MAX_GG), gg_wcd(MAX_GG), gg_oe(MAX_GG), gg_he(MAX_GG)
    type(gate_grp_t), allocatable :: ggs(:)
    integer(c_int32_t) :: cg_str_id(MAX_CG), cg_shape(MAX_CG), cg_nbar(MAX_CG)
    real(c_float) :: cg_rise(MAX_CG), cg_span(MAX_CG), cg_len(MAX_CG), cg_mann(MAX_CG)
    real(c_float) :: cg_ke(MAX_CG), cg_kx(MAX_CG), cg_zu(MAX_CG), cg_zd(MAX_CG)
    type(culv_grp_t), allocatable :: cgs(:)
    real(c_float), allocatable :: st_crise(:), st_cspan(:), st_clen(:), st_cmann(:), st_cke(:), st_ckx(:), st_czu(:), st_czd(:)
    real(c_float), allocatable :: st_bbed(:), st_blow(:), st_bw(:), st_ba(:), st_bcd(:)
    real(real64) :: best_diff, rs_st, rs_k, z_gw, q_gw_val
    real(real64) :: bw_zu_lo, bw_zu_hi, bw_zu_mid, bw_qs
    integer :: best_k, pass, g_idx, bw_str_i, bw_it
    logical :: ok, ok2, bw_has_str, require_convergence

    type(xs_geom_t), allocatable :: xs(:)
    type(sa_geom_t), allocatable :: sa(:)
    type(struct_conn_t), allocatable :: strs(:)
    type(reach_end_t), allocatable :: end_us(:), end_ds(:)
    logical, allocatable :: is_reach_start(:), is_reach_end(:), xs_covered(:), storage_cell(:)
    integer, allocatable :: reach_of_xs(:), xs_bc_kind(:), xs_bc_idx(:)
    integer, allocatable :: gw_xs_us(:), gw_xs_ds(:), lat_xs(:)
    integer(c_int32_t), allocatable :: ics2node(:)
    integer(c_int32_t) :: has_ics2node
    integer :: n_nd, n_rset, n_rg, n_ps1d, n_mp, nd_i, rs_i, op_i, ps_i, gi_k, ctrl_xs
    type(overflow_motion_t), allocatable :: motion(:)
    logical :: new_setting
    type(nav_dam_t), allocatable :: nav_dams(:)
    type(rule_set_t), allocatable :: rsets(:)
    type(rule_gate_t), allocatable :: rgates(:)
    type(pump_sta_1d_t), allocatable :: pumps_1d(:)
    type(modpuls_rc_t), allocatable :: modpuls_rcs(:)
    integer, allocatable :: xs_mp_idx(:), str_nd_idx(:)
    real(real64) :: nd_z_tgt, nd_b_tgt, nd_q_des, nd_monitor, nd_pool, nd_clock, nd_begin, previous_dt
    logical :: nd_rapid, nd_due, nd_hinge
    real(real64) :: nd_mean_flow, nd_elapsed

    real(real64), allocatable :: z_curr(:), z_prev(:), q_curr(:), q_prev(:)
    real(real64), allocatable :: q_cum(:)
    real(real64), allocatable :: Jmat(:, :), Rvec(:), dx_vec(:)
    real(real64), allocatable :: z_try(:), q_try(:), zsa_try(:)
    real(real64), allocatable :: z_best(:), q_best(:), zsa_best(:)
    real(real64) :: step_relax, prev_max_dz, worst_dz, prev_worst_dz, best_err, max_dz_raw
    integer :: worst_i, prev_worst_i

    real(c_double), allocatable :: out_time(:), out_qcum(:, :)
    real(c_float),  allocatable :: out_dt(:), out_ws(:, :), out_q(:, :), out_qlat(:, :)
    real(c_float),  allocatable :: out_vc(:, :), out_vt(:, :), out_sa_ws(:, :), out_sa_q(:, :)
    real(c_float), allocatable :: max_stage(:, :), min_stage(:, :), max_flow(:, :), min_flow(:, :), max_velocity(:, :)
    integer(c_int32_t), allocatable :: iter_blk(:, :)
    real(c_float),  allocatable :: iter_err(:, :)
    character(len=19), allocatable :: out_ts19(:)
    character(len=22), allocatable :: out_ts22(:)
    character(len=42), allocatable :: xs_only_str(:)
    integer :: iu_bco, iu_ic, ios_bco, ios_ic

    err_flag = 0
    call cpu_time(t_start_cpu)
    g = params%g_acc
    phi_u = merge(1.0d0, 1.4859d0, params%is_si)
    max_wse_err_global = 0.0d0

    rc = h5_dims(fid, 'Geometry/Cross Sections/Attributes', ndims, d0, d1)
    if (rc /= 0 .or. d0 <= 0) then
      err_flag = -1; return
    end if
    nxs = d0

    allocate(xs_riv(nxs), xs_rch(nxs), xs_rs(nxs), xs_name(nxs), geom_of_ics(nxs))
    allocate(f_ll(nxs), f_lc(nxs), f_lr(nxs), f_ct(nxs), f_ex(nxs))
    rc = un_h5_read_xs_attrs(fid, nxs, xs_riv, xs_rch, xs_rs, xs_name, f_ll, f_lc, f_lr, f_ct, f_ex)
    rc = un_h5_read_xs_ics_map(fid, nxs, geom_of_ics)

    allocate(xs(nxs))
    do i = 1, nxs
      g_idx = geom_of_ics(i)
      if (g_idx < 1 .or. g_idx > nxs) g_idx = i
      xs(i)%river = xs_riv(g_idx); xs(i)%reach = xs_rch(g_idx)
      xs(i)%rs = xs_rs(g_idx); xs(i)%name = xs_name(g_idx)
      xs(i)%len_lob = max(0.0d0, dble(f_ll(g_idx)))
      xs(i)%len_ch  = max(1.0d0, dble(f_lc(g_idx)))
      xs(i)%len_rob = max(0.0d0, dble(f_lr(g_idx)))
      if (xs(i)%len_lob > 0.0d0 .and. xs(i)%len_rob > 0.0d0) then
        xs(i)%len_ob = 0.5d0 * (xs(i)%len_lob + xs(i)%len_rob)
      else if (xs(i)%len_lob > 0.0d0) then
        xs(i)%len_ob = xs(i)%len_lob
      else if (xs(i)%len_rob > 0.0d0) then
        xs(i)%len_ob = xs(i)%len_rob
      else
        xs(i)%len_ob = xs(i)%len_ch
      end if
      xs(i)%contr = dble(f_ct(g_idx)); xs(i)%expan = dble(f_ex(g_idx))
    end do
    ! Initial metadata is in geometry order. From this point onward,
    ! reach grouping, sediment input and all result columns use ICS order.
    do i = 1, nxs
      xs_riv(i)  = xs(i)%river
      xs_rch(i)  = xs(i)%reach
      xs_rs(i)   = xs(i)%rs
      xs_name(i) = xs(i)%name
    end do
    if (h5_path_exists(fid, 'Geometry/GeomPreprocess/XSEC Properties/SLGV')) then
      rc = h5_dims(fid, 'Geometry/GeomPreprocess/XSEC Properties/SLGV', ndims, d0, d1)
      if (rc == 0 .and. d0 == nxs) then
        allocate(f_slgv(nxs))
        rc = h5_read_f32(fid, 'Geometry/GeomPreprocess/XSEC Properties/SLGV', f_slgv, nxs)
        if (rc > 0) then
          do i = 1, nxs
            if (f_slgv(i) == f_slgv(i) .and. f_slgv(i) > 0.0_c_float) xs(i)%len_ob = dble(f_slgv(i))
          end do
        end if
        deallocate(f_slgv)
      end if
    end if

    rc = h5_dims(fid, 'Geometry/GeomPreprocess/Property Tables/XSEC Info', ndims, d0, d1)
    if (rc == 0 .and. d0 >= nxs .and. d1 >= 2) then
      allocate(xsec_info(d1, d0))
      rc = h5_read_i32(fid, 'Geometry/GeomPreprocess/Property Tables/XSEC Info', xsec_info, d0*d1)
    else
      rc = h5_dims(fid, 'Geometry/Cross Sections/Property Tables/XSEC Info', ndims, d0, d1)
      if (rc == 0 .and. d0 > 0 .and. d1 >= 2) then
        allocate(xsec_info(d1, max(nxs, d0)))
        xsec_info = 0
        rc = h5_read_i32(fid, 'Geometry/Cross Sections/Property Tables/XSEC Info', xsec_info, d0*d1)
      else
        allocate(xsec_info(2, nxs))
        xsec_info = 0
        rc = 0
      end if
    end if
    if (rc < 0) then
      err_flag = -1
      return
    end if

    rc = h5_dims(fid, 'Geometry/GeomPreprocess/Property Tables/XSEC Value', ndims, d0, d1)
    if (rc /= 0 .or. d0 <= 0) then
      rc = h5_dims(fid, 'Geometry/Cross Sections/Property Tables/XSEC Value', ndims, d0, d1)
      ntot_xval = 1
      if (rc == 0) ntot_xval = max(1, d0)
      allocate(xsec_val_f32(23, ntot_xval), xsec_val(23, ntot_xval))
      xsec_val_f32 = 0.0_c_float
      if (rc == 0 .and. d0 > 0 .and. d1 == 23) then
        rc = h5_read_f32(fid, 'Geometry/Cross Sections/Property Tables/XSEC Value', xsec_val_f32, size(xsec_val_f32))
      end if
    else
      ntot_xval = d0
      allocate(xsec_val_f32(23, ntot_xval), xsec_val(23, ntot_xval))
      if (d1 == 23) rc = h5_read_f32(fid, 'Geometry/GeomPreprocess/Property Tables/XSEC Value', xsec_val_f32, size(xsec_val_f32))
    end if
    if (rc /= size(xsec_val_f32)) then
      ! Regenerate unavailable tables from station/elevation points.
      xsec_val_f32 = 0.0_c_float
      xsec_info = 0
    end if
    xsec_val = dble(xsec_val_f32)
    deallocate(xsec_val_f32)

    do i = 1, nxs
      g_idx = geom_of_ics(i)
      if (g_idx < 1 .or. g_idx > nxs) g_idx = i
      xs(i)%i_start = xsec_info(1, g_idx) + 1
      xs(i)%n_pts   = xsec_info(2, g_idx)
      if (xs(i)%i_start < 1 .or. xs(i)%n_pts > ntot_xval - xs(i)%i_start + 1) then
        xs(i)%n_pts = 0
      else if (xs(i)%n_pts > 0) then
        if (.not. all(ieee_is_finite(xsec_val(:,xs(i)%i_start:xs(i)%i_start+xs(i)%n_pts-1)))) then
          xs(i)%n_pts = 0
          cycle
        end if
        xs(i)%z_min = xsec_val(1, xs(i)%i_start)
        xs(i)%z_max = xsec_val(1, xs(i)%i_start + xs(i)%n_pts - 1)
      end if
    end do
    ! Reconstruct full hydraulic property tables for any cross section with truncated HTAB (U3)
    call rebuild_truncated_htabs(fid, nxs, geom_of_ics, phi_u, xs, xsec_val, ntot_xval)
    if (any(xs%n_pts <= 0)) then
      err_flag = -1
      return
    end if

    ! Read preprocessed ICS2NODE map so inline structures match the active computational network
    allocate(ics2node(nxs))
    has_ics2node = 0_c_int32_t
    rc = un_h5_read_ics2node(fid, nxs, ics2node, has_ics2node)

    ! Reach Connections
    rc = h5_dims(fid, 'Geometry/GeomPreprocess/Reach Connections/ICSU', ndims, d0, d1)
    if (rc == 0 .and. d0 > 0) then
      nreach = d0
      allocate(icsu(nreach), icsd(nreach), iustyp(nreach), idstyp(nreach))
      allocate(irucon(5, nreach), irdcon(5, nreach), qsignu(5, nreach), qsignd(5, nreach))
      icsu = 0; icsd = 0; iustyp = 0; idstyp = 0; irucon = 0; irdcon = 0; qsignu = 1.0; qsignd = 1.0
      rc = h5_read_i32(fid, 'Geometry/GeomPreprocess/Reach Connections/ICSU',   icsu, nreach)
      rc = h5_read_i32(fid, 'Geometry/GeomPreprocess/Reach Connections/ICSD',   icsd, nreach)
      rc = h5_read_i32(fid, 'Geometry/GeomPreprocess/Reach Connections/IUSTYP', iustyp, nreach)
      rc = h5_read_i32(fid, 'Geometry/GeomPreprocess/Reach Connections/IDSTYP', idstyp, nreach)
      rc = h5_read_i32(fid, 'Geometry/GeomPreprocess/Reach Connections/IRUCON', irucon, 5*nreach)
      rc = h5_read_i32(fid, 'Geometry/GeomPreprocess/Reach Connections/IRDCON', irdcon, 5*nreach)
      rc = h5_read_f32(fid, 'Geometry/GeomPreprocess/Reach Connections/QSIGNU', qsignu, 5*nreach)
      rc = h5_read_f32(fid, 'Geometry/GeomPreprocess/Reach Connections/QSIGND', qsignd, 5*nreach)
    else
      ! Group contiguous River/Reach XS
      nreach = 1
      do i = 2, nxs
        if (xs_riv(i) /= xs_riv(i-1) .or. xs_rch(i) /= xs_rch(i-1)) nreach = nreach + 1
      end do
      allocate(icsu(nreach), icsd(nreach), iustyp(nreach), idstyp(nreach))
      allocate(irucon(5, nreach), irdcon(5, nreach), qsignu(5, nreach), qsignd(5, nreach))
      iustyp = 0; idstyp = 0; irucon = 0; irdcon = 0; qsignu = 1.0; qsignd = 1.0
      r = 1; icsu(1) = 1
      do i = 2, nxs
        if (xs_riv(i) /= xs_riv(i-1) .or. xs_rch(i) /= xs_rch(i-1)) then
          icsd(r) = i - 1
          r = r + 1
          icsu(r) = i
        end if
      end do
      icsd(nreach) = nxs
    end if

    allocate(end_us(nreach), end_ds(nreach))
    call build_junction_groups(nreach, iustyp, idstyp, irucon, irdcon, end_us, end_ds, njunc)

    allocate(is_reach_start(nxs), is_reach_end(nxs), reach_of_xs(nxs))
    is_reach_start = .false.; is_reach_end = .false.; reach_of_xs = 1
    do r = 1, nreach
      if (icsu(r) >= 1 .and. icsu(r) <= nxs .and. icsd(r) >= icsu(r) .and. icsd(r) <= nxs) then
        is_reach_start(icsu(r)) = .true.
        is_reach_end(icsd(r))   = .true.
        do i = icsu(r), icsd(r)
          reach_of_xs(i) = r
        end do
      end if
    end do

    ! Storage Areas
    nsa = 0
    rc = h5_dims(fid, 'Geometry/Storage Areas/Attributes', ndims, d0, d1)
    if (rc == 0 .and. d0 > 0) then
      err_flag = -1
      if (ndims /= 1) return
      nsa = d0
      allocate(sa_names(nsa), sa_modes(nsa), sa_avg_a(nsa), sa_min_e(nsa), sa(nsa))
      rc = un_h5_read_sa_attrs(fid, nsa, sa_names, sa_modes, sa_avg_a, sa_min_e)
      if (rc /= 0) return
      allocate(sa_ve_info(2, nsa))
      sa_ve_info = 0
      ntot_ve = 0
      if (any(index(sa_modes, 'Elev') > 0)) then
        rc = h5_dims(fid, 'Geometry/Storage Areas/Volume Elevation Info', ndims, d0, d1)
        if (rc /= 0 .or. ndims /= 2 .or. d0 /= nsa .or. d1 /= 2) return
        rc = h5_read_i32(fid, 'Geometry/Storage Areas/Volume Elevation Info', sa_ve_info, 2*nsa)
        if (rc /= 2*nsa) return
        rc = h5_dims(fid, 'Geometry/Storage Areas/Volume Elevation Values', ndims, d0, d1)
        if (rc /= 0 .or. ndims /= 2 .or. d0 < 2 .or. d1 /= 2) return
        ntot_ve = d0
        allocate(ve_val_f32(2, ntot_ve), ve_val(2, ntot_ve))
        rc = h5_read_f32(fid, 'Geometry/Storage Areas/Volume Elevation Values', ve_val_f32, 2*ntot_ve)
        if (rc /= 2*ntot_ve) return
        ve_val = dble(ve_val_f32)
        deallocate(ve_val_f32)
      else
        allocate(ve_val(2, 0))
      end if
      do i = 1, nsa
        sa(i)%name = sa_names(i)
        sa(i)%mode = sa_modes(i)
        sa(i)%vol_scale = params%vol_div
        if (index(sa(i)%mode, 'Elev') > 0) then
          sa(i)%n_pts = sa_ve_info(2, i)
          if (sa(i)%n_pts < 2 .or. sa_ve_info(1, i) < 0) return
          if (sa_ve_info(1, i) > ntot_ve - sa(i)%n_pts) return
          sa(i)%v_start = sa_ve_info(1, i) + 1
          do j = sa(i)%v_start, sa(i)%v_start + sa(i)%n_pts - 1
            if (.not. all(ieee_is_finite(ve_val(:, j))) .or. ve_val(1, j) < 0.0d0) return
            if (j == sa(i)%v_start) cycle
            if (ve_val(2, j) <= ve_val(2, j-1) .or. ve_val(1, j) < ve_val(1, j-1)) return
          end do
          sa(i)%min_elev = ve_val(2, sa(i)%v_start)
        else
          if (.not. ieee_is_finite(sa_avg_a(i)) .or. sa_avg_a(i) <= 0.0) return
          if (.not. ieee_is_finite(sa_min_e(i))) return
          sa(i)%avg_area = dble(sa_avg_a(i))
          sa(i)%min_elev = dble(sa_min_e(i))
        end if
        sa(i)%z_curr = sa(i)%min_elev
        do j = 1, params%n_init_sa
          if (trim(adjustl(sa(i)%name)) == trim(adjustl(params%init_sa_name(j)))) then
            sa(i)%z_curr = params%init_sa_z(j)
            exit
          end if
        end do
        sa(i)%z_prev = sa(i)%z_curr
      end do
      err_flag = 0
    else
      allocate(sa(1), ve_val(2, 1)); ve_val = 0.0d0
    end if

    ! Structures
    nst = 0
    ngg = 0
    ncg = 0
    rc = h5_dims(fid, 'Geometry/Structures/Attributes', ndims, d0, d1)
    if (rc == 0 .and. d0 > 0) then
      nst = d0
      allocate(st_type(nst), st_riv(nst), st_rch(nst), st_rs(nst), st_group(nst))
      allocate(st_ut(nst), st_us(nst), st_dt(nst), st_ds(nst))
      allocate(st_wc(nst), st_wm(nst), st_ww(nst), st_prof_z(nst), st_prof_len(nst), st_lwdist(nst), strs(nst))
      allocate(st_cshape(nst), st_cnbar(nst), st_flap(nst), st_ngg(nst), st_lwspan(nst))
      allocate(st_pstart(nst), st_pcnt(nst), st_psta_f32(MAX_PROF_PTS), st_pel_f32(MAX_PROF_PTS))
      allocate(pt_ibuf_idx(MAX_PT_ROWS), pt_ibuf_cnt(MAX_PT_ROWS), pt_fbuf_q(MAX_PT_VALS), pt_fbuf_hw(MAX_PT_VALS))
      allocate(st_crise(nst), st_cspan(nst), st_clen(nst), st_cmann(nst), st_cke(nst), st_ckx(nst), st_czu(nst), st_czd(nst))
      allocate(st_bbed(nst), st_blow(nst), st_bw(nst), st_ba(nst), st_bcd(nst))
      rc = un_h5_read_struct_attrs(fid, nst, st_type, st_riv, st_rch, st_rs, &
           st_ut, st_us, st_dt, st_ds, st_wc, st_wm, st_ww)
      rc = un_h5_read_struct_extra(fid, nst, st_group, st_flap, st_ngg, st_lwspan)
      rc = un_h5_read_struct_lw_dist(fid, nst, st_lwdist)
      st_prof_z = 0.0_c_float; st_prof_len = 0.0_c_float
      rc = un_h5_read_struct_profiles(fid, nst, st_prof_z, st_prof_len)
      n_prof_tot = 0; st_pstart = 1; st_pcnt = 0
      rc_aux = un_h5_read_struct_profiles_full(fid, nst, MAX_PROF_PTS, st_pstart, st_pcnt, &
           st_psta_f32, st_pel_f32, n_prof_tot)
      if (rc_aux == 0 .and. n_prof_tot > 0) then
        allocate(prof_sta(n_prof_tot), prof_elev(n_prof_tot))
        prof_sta(1:n_prof_tot)  = dble(st_psta_f32(1:n_prof_tot))
        prof_elev(1:n_prof_tot) = dble(st_pel_f32(1:n_prof_tot))
      else
        allocate(prof_sta(1), prof_elev(1)); prof_sta = 0.0d0; prof_elev = 0.0d0
      end if
      deallocate(st_psta_f32, st_pel_f32)
      rc = un_h5_read_struct_hyd(fid, nst, st_cshape, st_cnbar, st_crise, st_cspan, st_clen, &
           st_cmann, st_cke, st_ckx, st_czu, st_czd, st_bbed, st_blow, st_bw, st_ba, st_bcd)
      do i = 1, nst
        ! Match XS by River + Reach + immediate upstream Station (rs_k >= rs_st)
        call parse_rs_f64(st_rs(i), rs_st, ok)
        best_k = 0
        best_diff = 1.0d30
        do k = 1, nxs
          if (trim(adjustl(xs(k)%river)) == trim(adjustl(st_riv(i))) .and. &
              trim(adjustl(xs(k)%reach)) == trim(adjustl(st_rch(i)))) then
            if (best_k == 0) best_k = k
            if (ok) then
              call parse_rs_f64(xs(k)%rs, rs_k, ok2)
              if (ok2) then
                if (rs_k >= rs_st - 1.0d-9) then
                  if (rs_k - rs_st < best_diff) then
                    best_diff = rs_k - rs_st
                    best_k = k
                  end if
                else
                  if (abs(rs_k - rs_st) + 1.0d6 < best_diff) then
                    best_diff = abs(rs_k - rs_st) + 1.0d6
                    best_k = k
                  end if
                end if
              end if
            end if
          end if
        end do
        if (best_k > 0) then
          strs(i)%xs_us = best_k
          ok2 = .false.
          if (best_k < nxs) then
            if (reach_of_xs(best_k) == reach_of_xs(best_k+1)) then
              strs(i)%xs_ds = best_k + 1
              ok2 = .true.
            end if
          end if
          if ((.not. ok2) .and. best_k > 1) then
            if (reach_of_xs(best_k-1) == reach_of_xs(best_k)) then
              strs(i)%xs_us = best_k - 1
              strs(i)%xs_ds = best_k
            end if
          end if
        end if

        strs(i)%weir_coef = 2.6d0
        if (st_wc(i) == st_wc(i) .and. st_wc(i) > 0.0_c_float) strs(i)%weir_coef = max(0.5d0, dble(st_wc(i)))
        if (st_wm(i) == st_wm(i)) then
          strs(i)%weir_elev = dble(st_wm(i))
        else if (rc == 0 .and. st_prof_z(i) == st_prof_z(i)) then
          strs(i)%weir_elev = dble(st_prof_z(i))
        else if (strs(i)%xs_us > 0) then
          strs(i)%weir_elev = xs(strs(i)%xs_us)%z_min + 2.0d0
        else
          strs(i)%weir_elev = 0.0d0
        end if
        if (rc == 0 .and. st_prof_len(i) == st_prof_len(i) .and. st_prof_len(i) > 0.0_c_float) then
          strs(i)%weir_len = dble(st_prof_len(i))
        else if (st_ww(i) == st_ww(i) .and. st_ww(i) > 0.0_c_float) then
          strs(i)%weir_len = dble(st_ww(i))
        else
          strs(i)%weir_len = 50.0d0
        end if

#ifdef RAS_WITH_SEDIMENT
        if (index(st_type(i), 'Lateral') > 0) then
          strs(i)%sa_idx = 0
          do j = 1, nsa
            if (trim(adjustl(sa(j)%name)) == trim(adjustl(st_ds(i))) .or. &
                trim(adjustl(sa(j)%name)) == trim(adjustl(st_us(i)))) then
              strs(i)%kind = 2
              strs(i)%sa_idx = j
              exit
            end if
          end do
          if (strs(i)%sa_idx == 0 .and. st_ngg(i) > 0) strs(i)%kind = 2
#else
        if (index(st_type(i), 'Lateral') > 0 .and. nsa > 0) then
          do j = 1, nsa
            if (trim(adjustl(sa(j)%name)) == trim(adjustl(st_ds(i))) .or. &
                trim(adjustl(sa(j)%name)) == trim(adjustl(st_us(i)))) then
              strs(i)%kind = 2
              strs(i)%sa_idx = j
              exit
            end if
          end do
#endif
        else if (index(st_type(i), 'Connection') > 0 .and. nsa > 1) then
          do j = 1, nsa
            if (trim(adjustl(sa(j)%name)) == trim(adjustl(st_us(i)))) strs(i)%sa_us = j
            if (trim(adjustl(sa(j)%name)) == trim(adjustl(st_ds(i)))) strs(i)%sa_ds = j
          end do
          if (strs(i)%sa_us > 0 .and. strs(i)%sa_ds > 0 .and. strs(i)%sa_us /= strs(i)%sa_ds) strs(i)%kind = 3
        else if (index(st_type(i), 'Inline') > 0) then
          strs(i)%kind = 1
        else if (index(st_type(i), 'Culvert') > 0) then
          strs(i)%kind = 4
        else if (index(st_type(i), 'Bridge') > 0) then
          strs(i)%kind = 5
        end if
        strs(i)%culv_shape = st_cshape(i)
        strs(i)%culv_nbar  = st_cnbar(i)
        strs(i)%culv_rise  = dble(st_crise(i))
        strs(i)%culv_span  = dble(st_cspan(i))
        strs(i)%culv_len   = dble(st_clen(i))
        strs(i)%culv_mann  = dble(st_cmann(i))
        strs(i)%culv_ke    = dble(st_cke(i))
        strs(i)%culv_kx    = dble(st_ckx(i))
        strs(i)%culv_z_us  = dble(st_czu(i))
        strs(i)%culv_z_ds  = dble(st_czd(i))
        strs(i)%br_bed_z     = dble(st_bbed(i))
        strs(i)%br_low_chord = dble(st_blow(i))
        strs(i)%br_width     = dble(st_bw(i))
        strs(i)%br_area      = dble(st_ba(i))
        strs(i)%br_cd        = dble(st_bcd(i))
        strs(i)%flap_gates   = st_flap(i)
        strs(i)%hw_dist      = max(0.0d0, dble(st_lwdist(i)))
        if (strs(i)%kind == 2 .and. strs(i)%xs_us >= 1 .and. strs(i)%xs_us <= nxs) then
          strs(i)%cell_len = max(1.0d0, xs(strs(i)%xs_us)%len_ch)
        else
          strs(i)%cell_len = 0.0d0
        end if
        strs(i)%prof_start   = st_pstart(i)
        strs(i)%prof_cnt     = st_pcnt(i)
        if (st_pcnt(i) >= 1 .and. st_pstart(i) >= 1 .and. st_pstart(i) + st_pcnt(i) - 1 <= size(prof_elev)) then
          strs(i)%prof_min_z = minval(prof_elev(st_pstart(i) : st_pstart(i) + st_pcnt(i) - 1))
        else
          strs(i)%prof_min_z = strs(i)%weir_elev
        end if
        strs(i)%has_pt       = .false.
        if (len_trim(st_group(i)) > 0 .and. (strs(i)%kind == 4 .or. strs(i)%kind == 5)) then
          if (un_h5_read_struct_proptab(fid, trim(st_group(i)), len_trim(st_group(i)), &
               MAX_PT_ROWS, MAX_PT_VALS, pt_nc_tmp, pt_ibuf_idx, pt_ibuf_cnt, &
               pt_fbuf_q, pt_fbuf_hw, pt_nv_tmp) == 0) then
            strs(i)%has_pt = .true.
            strs(i)%pt_nc  = pt_nc_tmp
            allocate(strs(i)%pt_idx(pt_nc_tmp), strs(i)%pt_cnt(pt_nc_tmp))
            allocate(strs(i)%pt_q(pt_nv_tmp), strs(i)%pt_hw(pt_nv_tmp))
            strs(i)%pt_idx(1:pt_nc_tmp) = pt_ibuf_idx(1:pt_nc_tmp)
            strs(i)%pt_cnt(1:pt_nc_tmp) = pt_ibuf_cnt(1:pt_nc_tmp)
            strs(i)%pt_q(1:pt_nv_tmp)   = dble(pt_fbuf_q(1:pt_nv_tmp))
            strs(i)%pt_hw(1:pt_nv_tmp)  = dble(pt_fbuf_hw(1:pt_nv_tmp))
          end if
        end if
      end do
      deallocate(pt_ibuf_idx, pt_ibuf_cnt, pt_fbuf_q, pt_fbuf_hw)
      rc_aux = un_h5_read_gate_groups(fid, MAX_GG, ngg, gg_str_id, gg_names, gg_openings, &
           gg_method, gg_w, gg_h, gg_inv, gg_scd, gg_rcd, gg_ocd, gg_wcd, gg_oe, gg_he, gg_ref)
      if (rc_aux == 0 .and. ngg > 0) then
        allocate(ggs(ngg))
        do i = 1, ngg
          ggs(i)%str_idx   = gg_str_id(i)
          ggs(i)%name      = gg_names(i)
          ggs(i)%openings  = gg_openings(i)
          ggs(i)%method    = gg_method(i)
          ggs(i)%head_reference = gg_ref(i)
          ggs(i)%width     = dble(gg_w(i))
          ggs(i)%height    = dble(gg_h(i))
          ggs(i)%invert    = dble(gg_inv(i))
          ggs(i)%sluice_cd = dble(gg_scd(i))
          ggs(i)%radial_cd = dble(gg_rcd(i))
          ggs(i)%orif_cd   = dble(gg_ocd(i))
          ggs(i)%weir_cd   = dble(gg_wcd(i))
          ggs(i)%open_exp  = dble(gg_oe(i))
          ggs(i)%head_exp  = dble(gg_he(i))
          ggs(i)%bc_idx    = 0
          do k = 1, nbc
            if (bcs(k)%kind == BC_GATE_TS .and. &
                str_ieq(bcs(k)%bcline, ggs(i)%name)) then
              if (ggs(i)%str_idx >= 1 .and. ggs(i)%str_idx <= nst) then
                if (len_trim(bcs(k)%river) > 0 .and. &
                    (.not. str_ieq(bcs(k)%river, st_riv(ggs(i)%str_idx)))) cycle
                if (len_trim(bcs(k)%reach) > 0 .and. &
                    (.not. str_ieq(bcs(k)%reach, st_rch(ggs(i)%str_idx)))) cycle
                if (len_trim(bcs(k)%rs) > 0 .and. &
                    (.not. str_ieq(bcs(k)%rs, st_rs(ggs(i)%str_idx)))) cycle
              end if
              ggs(i)%bc_idx = k
              exit
            end if
          end do
        end do
      else
        ngg = 0
        allocate(ggs(1))
      end if
      rc_aux = un_h5_read_culvert_groups(fid, MAX_CG, ncg, cg_str_id, cg_shape, cg_nbar, &
           cg_rise, cg_span, cg_len, cg_mann, cg_ke, cg_kx, cg_zu, cg_zd)
      if (rc_aux == 0 .and. ncg > 0) then
        allocate(cgs(ncg))
        do i = 1, ncg
          cgs(i)%str_idx = cg_str_id(i)
          cgs(i)%shape   = cg_shape(i)
          cgs(i)%nbar    = cg_nbar(i)
          cgs(i)%rise    = dble(cg_rise(i))
          cgs(i)%span    = dble(cg_span(i))
          cgs(i)%len     = dble(cg_len(i))
          cgs(i)%mann    = dble(cg_mann(i))
          cgs(i)%ke      = dble(cg_ke(i))
          cgs(i)%kx      = dble(cg_kx(i))
          cgs(i)%z_us    = dble(cg_zu(i))
          cgs(i)%z_ds    = dble(cg_zd(i))
          if (cgs(i)%str_idx >= 1 .and. cgs(i)%str_idx <= nst) then
            cgs(i)%flap_gates = strs(cgs(i)%str_idx)%flap_gates
          end if
        end do
      else
        ncg = 0
        allocate(cgs(1))
      end if
      ! Load optional .gNN physical structure extras (Ogee spillway parameters & lateral culvert stations)
      call load_geom_struct_extras(params%geom_path, nst, st_riv, st_rch, st_rs, strs, ncg, cgs, ngg, ggs)
      ! Determine multi-cell river span [xs_us .. xs_end] for lateral structures (kind == 2)
      do i = 1, nst
        strs(i)%xs_end = strs(i)%xs_us
        if (strs(i)%kind == 2 .and. strs(i)%xs_us >= 1 .and. strs(i)%xs_us < nxs) then
          bw_span_d = strs(i)%hw_dist + max(0.0d0, strs(i)%weir_len)
          do k = 1, ncg
            if (cgs(k)%str_idx == i .and. cgs(k)%sta >= 0.0d0) then
              bw_span_d = max(bw_span_d, strs(i)%hw_dist + cgs(k)%sta)
            end if
          end do
          do k = 1, ngg
            if (ggs(k)%str_idx == i .and. allocated(ggs(k)%centers)) then
              bw_span_d = max(bw_span_d, strs(i)%hw_dist + maxval(ggs(k)%centers))
            end if
          end do
          bw_dx = 0.0d0
          bw_cc = strs(i)%xs_us
          do while (bw_cc < nxs)
            if (reach_of_xs(bw_cc) /= reach_of_xs(bw_cc + 1)) exit
            bw_dx = bw_dx + max(1.0d0, xs(bw_cc)%len_ch)
            strs(i)%xs_end = bw_cc
            if (bw_dx >= bw_span_d - 1.0d-4) exit
            bw_cc = bw_cc + 1
          end do
        end if
      end do
      ! Filter inline structures against preprocessed GeomPreprocess ICS2NODE when available:
      ! an inline structure sits between xs_us and xs_ds iff GeomPreprocess inserted a structure node
      ! (ics2node(xs_ds) - ics2node(xs_us) > 1).
      if (has_ics2node /= 0_c_int32_t) then
        do i = 1, nst
          if (strs(i)%kind == 1 .or. strs(i)%kind == 4 .or. strs(i)%kind == 5) then
            if (strs(i)%xs_us >= 1 .and. strs(i)%xs_ds == strs(i)%xs_us + 1 .and. strs(i)%xs_ds <= nxs) then
              if (ics2node(strs(i)%xs_ds) - ics2node(strs(i)%xs_us) <= 1) then
                strs(i)%kind = 0
              end if
            end if
          end if
        end do
      end if
      ! Match Inline Structure Outlet Time Series (BC_OUTLET_TS) and Outlet Rating Curves (BC_OUTLET_RC)
      do i = 1, nst
        if (strs(i)%kind /= 1) cycle
        call parse_rs_f64(st_rs(i), rs_st, ok)
        do k = 1, nbc
          if (bcs(k)%kind /= BC_OUTLET_TS .and. bcs(k)%kind /= BC_OUTLET_RC) cycle
          if (trim(adjustl(bcs(k)%river)) /= trim(adjustl(st_riv(i)))) cycle
          if (len_trim(bcs(k)%reach) > 0 .and. &
              trim(adjustl(bcs(k)%reach)) /= trim(adjustl(st_rch(i)))) cycle
          call parse_rs_f64(bcs(k)%rs, rs_k, ok2)
          if ((ok .and. ok2 .and. abs(rs_k - rs_st) < 1.0d-4) .or. &
              trim(adjustl(bcs(k)%rs)) == trim(adjustl(st_rs(i)))) then
            if (bcs(k)%kind == BC_OUTLET_TS .and. strs(i)%outlet_bc_idx == 0) strs(i)%outlet_bc_idx = k
            if (bcs(k)%kind == BC_OUTLET_RC .and. strs(i)%outlet_rc_idx == 0) strs(i)%outlet_rc_idx = k
          end if
        end do
      end do
    else
      allocate(strs(1), ggs(1), cgs(1), prof_sta(1), prof_elev(1))
      prof_sta = 0.0d0; prof_elev = 0.0d0
    end if

    ! Bind U1 Navigation Dams, U2 Rule Operations / Rule Gates / 1D Pumps, and U4 Modified Puls RCs
    n_nd = params%n_nav_dams
    if (n_nd > 0 .and. allocated(params%nav_dams)) then
      allocate(nav_dams(n_nd))
      nav_dams(1:n_nd) = params%nav_dams(1:n_nd)
    else
      n_nd = 0
      allocate(nav_dams(1))
    end if
    allocate(motion(n_nd))
    allocate(str_nd_idx(max(1, nst)))
    str_nd_idx = 0
    do nd_i = 1, n_nd
      nav_dams(nd_i)%str_idx = 0
      nav_dams(nd_i)%hinge_xs = 0
      nav_dams(nd_i)%monitor_xs = node_to_xs(nav_dams(nd_i)%monitor_node, params, nxs)
      call parse_rs_f64(nav_dams(nd_i)%rs, rs_st, ok)
      do i = 1, nst
        if (strs(i)%kind /= 1) cycle
        if (.not. str_ieq(nav_dams(nd_i)%river, st_riv(i))) cycle
        if (len_trim(nav_dams(nd_i)%reach) > 0 .and. (.not. str_ieq(nav_dams(nd_i)%reach, st_rch(i)))) cycle
        call parse_rs_f64(st_rs(i), rs_k, ok2)
        if ((ok .and. ok2 .and. abs(rs_st - rs_k) < 1.0d-3) .or. str_ieq(nav_dams(nd_i)%rs, st_rs(i))) then
          nav_dams(nd_i)%str_idx = i
          str_nd_idx(i) = nd_i
          exit
        end if
      end do
      if (nav_dams(nd_i)%hinge_node > 0) then
        nav_dams(nd_i)%hinge_xs = node_to_xs(nav_dams(nd_i)%hinge_node, params, nxs)
      end if
      if (nav_dams(nd_i)%hinge_xs == 0 .and. len_trim(nav_dams(nd_i)%hinge_rs) > 0) then
        call parse_rs_f64(nav_dams(nd_i)%hinge_rs, rs_st, ok)
        do k = 1, nxs
          if (.not. str_ieq(nav_dams(nd_i)%hinge_river, xs(k)%river)) cycle
          if (len_trim(nav_dams(nd_i)%hinge_reach) > 0 .and. (.not. str_ieq(nav_dams(nd_i)%hinge_reach, xs(k)%reach))) cycle
          call parse_rs_f64(xs(k)%rs, rs_k, ok2)
          if ((ok .and. ok2 .and. abs(rs_st - rs_k) < 1.0d-3) .or. str_ieq(nav_dams(nd_i)%hinge_rs, xs(k)%rs)) then
            nav_dams(nd_i)%hinge_xs = k
            exit
          end if
        end do
      end if
      if (ngg > 0 .and. params%n_warmup == 0) then
        motion(nd_i)%limit = overflow_limit(ggs(1:ngg), nav_dams(nd_i)%str_idx, nav_dams(nd_i))
      end if
    end do

    n_ps1d = params%n_pumps_1d
    if (n_ps1d > 0 .and. allocated(params%pumps_1d)) then
      allocate(pumps_1d(n_ps1d))
      pumps_1d(1:n_ps1d) = params%pumps_1d(1:n_ps1d)
    else
      n_ps1d = 0
      allocate(pumps_1d(1))
    end if
    do ps_i = 1, n_ps1d
      pumps_1d(ps_i)%xs_from = 0; pumps_1d(ps_i)%xs_to = 0
      call parse_rs_f64(pumps_1d(ps_i)%from_rs, rs_st, ok)
      best_diff = 1.0d30
      do k = 1, nxs
        if (.not. str_ieq(pumps_1d(ps_i)%from_riv, xs(k)%river)) cycle
        if (len_trim(pumps_1d(ps_i)%from_rch) > 0 .and. (.not. str_ieq(pumps_1d(ps_i)%from_rch, xs(k)%reach))) cycle
        call parse_rs_f64(xs(k)%rs, rs_k, ok2)
        if (ok .and. ok2) then
          if (abs(rs_k - rs_st) < best_diff) then
            best_diff = abs(rs_k - rs_st); pumps_1d(ps_i)%xs_from = k
          end if
        else if (str_ieq(pumps_1d(ps_i)%from_rs, xs(k)%rs)) then
          pumps_1d(ps_i)%xs_from = k; exit
        end if
      end do
      call parse_rs_f64(pumps_1d(ps_i)%to_rs, rs_st, ok)
      best_diff = 1.0d30
      do k = 1, nxs
        if (.not. str_ieq(pumps_1d(ps_i)%to_riv, xs(k)%river)) cycle
        if (len_trim(pumps_1d(ps_i)%to_rch) > 0 .and. (.not. str_ieq(pumps_1d(ps_i)%to_rch, xs(k)%reach))) cycle
        call parse_rs_f64(xs(k)%rs, rs_k, ok2)
        if (ok .and. ok2) then
          if (abs(rs_k - rs_st) < best_diff) then
            best_diff = abs(rs_k - rs_st); pumps_1d(ps_i)%xs_to = k
          end if
        else if (str_ieq(pumps_1d(ps_i)%to_rs, xs(k)%rs)) then
          pumps_1d(ps_i)%xs_to = k; exit
        end if
      end do
    end do

    n_rg = params%n_rule_gates
    if (n_rg > 0 .and. allocated(params%rule_gates)) then
      allocate(rgates(n_rg))
      rgates(1:n_rg) = params%rule_gates(1:n_rg)
    else
      n_rg = 0
      allocate(rgates(1))
    end if
    do j = 1, n_rg
      rgates(j)%gg_idx = 0
      do i = 1, ngg
        if (str_ieq(rgates(j)%gate_name, ggs(i)%name)) then
          if (ggs(i)%str_idx >= 1 .and. ggs(i)%str_idx <= nst) then
            k = ggs(i)%str_idx
            if (.not. str_ieq(rgates(j)%river, st_riv(k))) cycle
            if (.not. str_ieq(rgates(j)%reach, st_rch(k))) cycle
            if (.not. str_ieq(rgates(j)%rs, st_rs(k))) cycle
#ifdef RAS_WITH_SEDIMENT
            if (strs(k)%kind == 2) then
              rgates(j)%gg_idx = i
              strs(k)%has_lateral_gate = .true.
              strs(k)%lowest_invert = min(strs(k)%lowest_invert, ggs(i)%invert)
              exit
            end if
#endif
            if (strs(k)%kind == 1) then
              rgates(j)%gg_idx = i
              exit
            end if
          end if
        end if
      end do
    end do

    n_rset = params%n_rule_sets
    if (n_rset > 0 .and. allocated(params%rule_sets)) then
      allocate(rsets(n_rset))
      rsets(1:n_rset) = params%rule_sets(1:n_rset)
    else
      n_rset = 0
      allocate(rsets(1))
    end if
    do rs_i = 1, n_rset
      rsets(rs_i)%pump_idx = 0
      if (rsets(rs_i)%target_kind == 2) then
        do ps_i = 1, n_ps1d
          if (str_ieq(rsets(rs_i)%pump_sta, pumps_1d(ps_i)%name)) then
            rsets(rs_i)%pump_idx = ps_i; exit
          end if
        end do
      end if
      do op_i = 1, rsets(rs_i)%n_ops
        rsets(rs_i)%ops(op_i)%ref_xs = 0
        if (rsets(rs_i)%ops(op_i)%op_type == 2 .and. &
            str_ieq(rsets(rs_i)%ops(op_i)%sim_group, 'Cross Sections')) then
          call parse_rs_f64(rsets(rs_i)%ops(op_i)%ref_rs, rs_st, ok)
          best_diff = 1.0d30
          do k = 1, nxs
            if (len_trim(rsets(rs_i)%ops(op_i)%ref_river) > 0 .and. &
                (.not. str_ieq(rsets(rs_i)%ops(op_i)%ref_river, xs(k)%river))) cycle
            if (len_trim(rsets(rs_i)%ops(op_i)%ref_reach) > 0 .and. &
                (.not. str_ieq(rsets(rs_i)%ops(op_i)%ref_reach, xs(k)%reach))) cycle
            call parse_rs_f64(xs(k)%rs, rs_k, ok2)
            if (ok .and. ok2) then
              if (abs(rs_k - rs_st) < best_diff) then
                best_diff = abs(rs_k - rs_st); rsets(rs_i)%ops(op_i)%ref_xs = k
              end if
            else if (str_ieq(rsets(rs_i)%ops(op_i)%ref_rs, xs(k)%rs)) then
              rsets(rs_i)%ops(op_i)%ref_xs = k; best_diff = 0.0d0; exit
            end if
          end do
          if (str_ieq(rsets(rs_i)%ops(op_i)%sim_func, 'Sediment Concentration')) then
            if (best_diff > 1.0d-6) then
              write(*,'(A,A)') 'Missing sediment rule cross section: ', trim(rsets(rs_i)%ops(op_i)%ref_rs)
              err_flag = -1
              return
            end if
#ifdef RAS_WITH_SEDIMENT
            if (.not. sed_cfg%has_sed) then
              err_flag = -1
              return
            end if
            if (rsets(rs_i)%target_kind == 1) then
              do j = 1, n_rg
                if (rgates(j)%gg_idx < 1) cycle
                if (str_ieq(rsets(rs_i)%river, rgates(j)%river) .and. &
                    str_ieq(rsets(rs_i)%reach, rgates(j)%reach) .and. str_ieq(rsets(rs_i)%rs, rgates(j)%rs)) exit
              end do
              if (j > n_rg) then
                write(*,'(A,A)') 'Missing sediment rule gate geometry: ', trim(rsets(rs_i)%rs)
                err_flag = -1
                return
              end if
            end if
#else
            write(*,'(A)') 'Sediment concentration rules require a sediment simulation'
            err_flag = -1
            return
#endif
          end if
        end if
      end do
    end do

    ! U4 Modified Puls Routing RCs
    n_mp = 0
    allocate(xs_mp_idx(nxs))
    xs_mp_idx = 0
    if (params%use_modpuls .and. params%n_modpuls > 0 .and. allocated(params%modpuls_rcs)) then
      n_mp = params%n_modpuls
      allocate(modpuls_rcs(n_mp))
      do j = 1, n_mp
        modpuls_rcs(j) = params%modpuls_rcs(j)
        modpuls_rcs(j)%xs_idx = 0
        call parse_rs_f64(modpuls_rcs(j)%rs, rs_st, ok)
        do k = 1, nxs
          if (len_trim(modpuls_rcs(j)%river) > 0 .and. (.not. str_ieq(modpuls_rcs(j)%river, xs(k)%river))) cycle
          if (len_trim(modpuls_rcs(j)%reach) > 0 .and. (.not. str_ieq(modpuls_rcs(j)%reach, xs(k)%reach))) cycle
          call parse_rs_f64(xs(k)%rs, rs_k, ok2)
          if ((ok .and. ok2 .and. abs(rs_k - rs_st) < 1.0d-2) .or. str_ieq(modpuls_rcs(j)%rs, xs(k)%rs)) then
            modpuls_rcs(j)%xs_idx = k
            xs_mp_idx(k) = j
            exit
          end if
        end do
      end do
    else
      allocate(modpuls_rcs(1))
    end if

    allocate(xs_covered(nxs))
    xs_covered = .false.
    do r = 1, nreach
      if (icsu(r) >= 1 .and. icsd(r) <= nxs .and. icsu(r) <= icsd(r)) then
        xs_covered(icsu(r):icsd(r)) = .true.
      end if
    end do

    allocate(gw_xs_us(max(1, ngw)), gw_xs_ds(max(1, ngw)), lat_xs(max(1, nbc)))
    gw_xs_us = 0; gw_xs_ds = 0; lat_xs = 0
    do i = 1, ngw
      if (gws(i)%xs_us > 0) then
        gw_xs_us(i) = node_to_xs(gws(i)%sa_idx, params, nxs)
        gw_xs_ds(i) = node_to_xs(gws(i)%xs_us, params, nxs)
        if (gw_xs_us(i) > 0 .and. gw_xs_ds(i) > 0 .and. gw_xs_us(i) > gw_xs_ds(i)) then
          k = gw_xs_us(i); gw_xs_us(i) = gw_xs_ds(i); gw_xs_ds(i) = k
        end if
      end if
    end do
    ! Inline structures impose an algebraic discharge relation without reach storage.
    allocate(storage_cell(nxs))
    storage_cell = xs_covered .and. .not. is_reach_end
    storage_cell(nxs) = .false.
    do k = 1, nst
      if (.not. any(strs(k)%kind == [1, 4, 5])) cycle
      i = strs(k)%xs_us
      if (i >= 1 .and. i <= nxs) storage_cell(i) = .false.
    end do
    do i = 1, nbc
      if (bcs(i)%kind /= BC_LAT_INFLOW) cycle
      k = node_to_xs(bcs(i)%xs_idx, params, nxs)
      if (k < 1 .or. k > nxs) then
        err_flag = -1
        return
      end if
      if (.not. storage_cell(k)) then
        err_flag = -1
        return
      end if
      lat_xs(i) = k
    end do

    ! Map External Boundary Conditions
    allocate(xs_bc_kind(nxs), xs_bc_idx(nxs))
    xs_bc_kind = 0; xs_bc_idx = 0
    k = 1
    do r = 1, nreach
      if (iustyp(r) == 0) then
        do while (k <= nbc)
          if (bcs(k)%kind == BC_FLOW_US .or. bcs(k)%kind == BC_STAGE) then
            xs_bc_kind(icsu(r)) = bcs(k)%kind
            xs_bc_idx(icsu(r))  = k
            k = k + 1
            exit
          end if
          k = k + 1
        end do
      end if
      if (idstyp(r) == 0) then
        do j = 1, nbc
          if (xs_bc_idx(icsd(r)) == 0 .and. &
             (bcs(j)%kind == BC_STAGE .or. bcs(j)%kind == BC_NORMAL_D .or. bcs(j)%kind == BC_RATING)) then
            if (.not. any(xs_bc_idx == j)) then
              xs_bc_kind(icsd(r)) = bcs(j)%kind
              xs_bc_idx(icsd(r))  = j
              exit
            end if
          end if
        end do
      end if
    end do

    ! Initialize Z & Q (map .bNN node IDs via hyd_locs -> XS index)
    allocate(z_curr(nxs), z_prev(nxs), q_curr(nxs), q_prev(nxs))
    allocate(q_cum(nxs), max_stage(nxs,3), min_stage(nxs,3), max_flow(nxs,3), min_flow(nxs,3), max_velocity(nxs,4))
    q_curr = 100.0d0
    do r = 1, nreach
      q1 = 100.0d0
      if (xs_bc_kind(icsu(r)) == BC_FLOW_US) q1 = eval_ts(bcs(xs_bc_idx(icsu(r))), 0.0d0)
      do j = 1, params%n_init_q
        k = node_to_xs(params%init_q_xs(j), params, nxs)
        if (k >= icsu(r) .and. k <= icsd(r)) then
          q1 = params%init_q_val(j); exit
        end if
      end do
      do i = icsu(r), icsd(r)
        q_curr(i) = q1
        do j = 1, params%n_init_q
          k = node_to_xs(params%init_q_xs(j), params, nxs)
          if (k == i) q_curr(i) = params%init_q_val(j)
        end do
      end do
    end do

    ! Initialize U2 rule gates and 1D pump states at t=0
    if (n_rset > 0 .or. n_rg > 0 .or. n_ps1d > 0) then
      call eval_rules_and_pumps_1d(n_rset, rsets, n_rg, rgates, n_ps1d, pumps_1d, nxs, z_curr, q_curr, &
                                   ggs, ngg, params%start_jdn, 0.0d0, max(1.0d0, params%dt_sec), .true.)
    end if

    do i = 1, nxs
      z_curr(i) = xs(i)%z_min + 1.0d0
    end do
    do pass = 1, max(2, nreach)
      do r = nreach, 1, -1
        i = icsd(r)
        if (end_ds(r)%junc_id == 0) then
          if (xs_bc_kind(i) == BC_STAGE) then
            z_curr(i) = eval_ts(bcs(xs_bc_idx(i)), 0.0d0)
          else if (xs_bc_kind(i) == BC_RATING) then
            bw_zu_lo = min(xs(i)%z_min + 0.02d0, bcs(xs_bc_idx(i))%t_sec(1))
            bw_zu_hi = max(xs(i)%z_max + 30.0d0, bcs(xs_bc_idx(i))%t_sec(bcs(xs_bc_idx(i))%n_pts) + 10.0d0)
            do bw_it = 1, 36
              bw_zu_mid = 0.5d0 * (bw_zu_lo + bw_zu_hi)
              if (eval_rating_curve(bcs(xs_bc_idx(i)), bw_zu_mid) < q_curr(i)) then
                bw_zu_lo = bw_zu_mid
              else
                bw_zu_hi = bw_zu_mid
              end if
            end do
            z_curr(i) = 0.5d0 * (bw_zu_lo + bw_zu_hi)
          else if (xs_bc_kind(i) == BC_NORMAL_D) then
            z_curr(i) = find_normal_wse(xs(i), xsec_val, q_curr(i), bcs(xs_bc_idx(i))%slope)
          else
            z_curr(i) = find_normal_wse(xs(i), xsec_val, q_curr(i), 0.0005d0)
          end if
          ! Only the initial subcritical profile is bounded by critical
          ! stage. The time-dependent boundary applies from warmup onward.
          if (params%reduce_inertia .and. params%n_warmup > 0) then
            z_curr(i) = max(z_curr(i), critical_stage(xs(i), xsec_val, q_curr(i), g))
          end if
        else if (end_ds(r)%junc_id < 0 .and. -end_ds(r)%junc_id <= nsa) then
          z_curr(i) = sa(-end_ds(r)%junc_id)%z_curr
        else
          z_curr(i) = -1.0d30
          do j = 1, nreach
            if (j /= r .and. end_us(j)%junc_id == end_ds(r)%junc_id) then
              z_curr(i) = max(z_curr(i), z_curr(icsu(j)))
            end if
          end do
          if (z_curr(i) < -1.0d20) z_curr(i) = xs(i)%z_min + 1.0d0
        end if
        backwater: do i = icsd(r) - 1, icsu(r), -1
          if (params%use_modpuls .and. xs_mp_idx(i) > 0) then
            z_curr(i) = eval_modpuls_z(modpuls_rcs(xs_mp_idx(i)), q_curr(i))
            cycle
          end if
          bw_has_str = .false.; bw_str_i = 0
          do k = 1, nst
            if ((strs(k)%kind == 1 .or. strs(k)%kind == 4 .or. strs(k)%kind == 5) .and. strs(k)%xs_us == i) then
              bw_has_str = .true.; bw_str_i = k; exit
            end if
          end do
          ! A navigation dam solves its initial pool and opening together.
          ! Other prescribed starting stages anchor the upstream profile.
          if (.not. bw_has_str .or. str_nd_idx(max(1,bw_str_i)) == 0) then
            do j = 1, params%n_init_rrr
              if (.not. str_ieq(params%init_rrr_riv(j), xs(i)%river)) cycle
              if (.not. str_ieq(params%init_rrr_rch(j), xs(i)%reach)) cycle
              if (.not. str_ieq(params%init_rrr_rs(j), xs(i)%rs)) cycle
              z_curr(i) = max(xs(i)%z_min, params%init_rrr_z(j))
              cycle backwater
            end do
          end if
          if (bw_has_str) then
            ! U1 Navigation Dam initial pool-elevation gate control at t=0
            if (strs(bw_str_i)%kind == 1 .and. str_nd_idx(bw_str_i) > 0) then
              nd_i = str_nd_idx(bw_str_i)
              nd_z_tgt = nav_dams(nd_i)%target_z
              ! The initial profile uses the primary control point. The other
              ! control points constrain discharge during gate operation.
              nd_z_tgt = max(nd_z_tgt, max(xs(i)%z_min + 0.05d0, z_curr(i+1) + 1.0d-3))
              nd_b_tgt = solve_navdam_opening(strs(bw_str_i), bw_str_i, nd_z_tgt, z_curr(i+1), q_curr(i+1), &
                           xs(i), xs(i+1), xsec_val, prof_sta, prof_elev, ggs, ngg, cgs, ncg, bcs, 0.0d0, &
                           g, phi_u, nav_dams(nd_i)%max_open)
              nd_b_tgt = max(nav_dams(nd_i)%min_open, nd_b_tgt)
              nav_dams(nd_i)%cur_open = nd_b_tgt
              call set_navigation_opening(ggs, ngg, bw_str_i, nd_b_tgt, nav_dams(nd_i)%max_open)
              if (motion(nd_i)%limit > 0.0d0) then
                ! Preserve the specified initial pool even if the gate limit
                ! prevents an equilibrium discharge at this elevation.
                z_curr(i) = nd_z_tgt
                motion(nd_i)%requested = nd_b_tgt
                motion(nd_i)%discharge = q_curr(i+1)
                nav_dams(nd_i)%cur_open = motion(nd_i)%limit
                call set_navigation_opening(ggs, ngg, bw_str_i, motion(nd_i)%limit, nav_dams(nd_i)%max_open)
                cycle backwater
              end if
            end if
            bw_zu_lo = max(xs(i)%z_min + 0.05d0, z_curr(i+1))
            ! Specific energy is not monotone down to the dry bed.
            ! Bracket the subcritical approach upstream of a gated dam.
            if (strs(bw_str_i)%kind == 1 .and. ngg > 0) then
              if (any(ggs(1:ngg)%str_idx == bw_str_i .and. ggs(1:ngg)%method <= 1)) then
                bw_zu_lo = max(bw_zu_lo,critical_stage(xs(i),xsec_val,q_curr(i+1),g))
              end if
            end if
            bw_qs = inline_struct_q(strs(bw_str_i), bw_zu_lo, z_curr(i+1), xs(i), xs(i+1), xsec_val, &
                                    prof_sta, prof_elev, ggs, ngg, cgs, ncg, bw_str_i, bcs, 0.0d0, g, phi_u, q_curr(i+1))
            if (bw_qs < q_curr(i+1)) then
              bw_zu_hi = bw_zu_lo + 10.0d0
              do bw_it = 1, 10
                bw_qs = inline_struct_q(strs(bw_str_i), bw_zu_hi, z_curr(i+1), xs(i), xs(i+1), xsec_val, &
                                        prof_sta, prof_elev, ggs, ngg, cgs, ncg, bw_str_i, bcs, 0.0d0, g, phi_u, q_curr(i+1))
                if (bw_qs >= q_curr(i+1)) exit
                bw_zu_lo = bw_zu_hi
                bw_zu_hi = bw_zu_hi + max(10.0d0, 2.0d0 * (bw_zu_hi - z_curr(i+1)))
              end do
              do bw_it = 1, 32
                bw_zu_mid = 0.5d0 * (bw_zu_lo + bw_zu_hi)
                bw_qs = inline_struct_q(strs(bw_str_i), bw_zu_mid, z_curr(i+1), xs(i), xs(i+1), xsec_val, &
                                        prof_sta, prof_elev, ggs, ngg, cgs, ncg, bw_str_i, bcs, 0.0d0, g, phi_u, q_curr(i+1))
                if (bw_qs < q_curr(i+1)) then
                  bw_zu_lo = bw_zu_mid
                else
                  bw_zu_hi = bw_zu_mid
                end if
              end do
              z_curr(i) = 0.5d0 * (bw_zu_lo + bw_zu_hi)
            else
              z_curr(i) = bw_zu_lo
            end if
          else
            ! The standard-step energy equation uses alpha. The routing
            ! momentum equation uses the separate beta column.
            call interp_htab(xs(i+1), xsec_val, z_curr(i+1), area2, k2, tw2, ac2, bt2, bw_alpha2)
            call interp_htab_parts(xs(i+1), xsec_val, z_curr(i+1), bw_al, bw_ac, bw_ar, bw_kl, bw_kc, bw_kr)
            bw_hv2 = min(2.0d0, bw_alpha2 * (q_curr(i+1) / max(0.5d0, area2)) ** 2 / (2.0d0 * g))
            bw_qs = 0.5d0 * (q_curr(i) + q_curr(i+1))
            bw_zu_lo = max(xs(i)%z_min + 0.05d0, z_curr(i+1) - 0.25d0)
            if (params%reduce_inertia) bw_zu_lo = max(xs(i)%z_min + 0.02d0, critical_stage(xs(i), xsec_val, q_curr(i), g))
            call interp_htab(xs(i), xsec_val, bw_zu_lo, area1, k1, tw1, ac1, bt1, bw_alpha1)
            call interp_htab_parts(xs(i), xsec_val, bw_zu_lo, bw_al, bw_ac, bw_ar, bw_kl1, bw_kc1, bw_kr1)
            bw_dx = max(1.0d0, ((bw_kl1 + bw_kl + bw_kr1 + bw_kr)*xs(i)%len_ob + (bw_kc1 + bw_kc)*xs(i)%len_ch) / &
                    max(1.0d-6, bw_kl1 + bw_kc1 + bw_kr1 + bw_kl + bw_kc + bw_kr))
            bw_hv1 = min(2.0d0, bw_alpha1 * (q_curr(i) / max(0.5d0, area1)) ** 2 / (2.0d0 * g))
            bw_he = merge(xs(i)%contr * (bw_hv2 - bw_hv1), xs(i)%expan * (bw_hv1 - bw_hv2), bw_hv2 >= bw_hv1)
            if (params%fric_method == 2) then
              sf2 = 0.5d0 * (q_curr(i) * abs(q_curr(i)) / max(1.0d0, k1 * k1) + &
                             q_curr(i+1) * abs(q_curr(i+1)) / max(1.0d0, k2 * k2))
            else
              sf2 = bw_qs * abs(bw_qs) / max(1.0d0, 0.25d0 * (k1 + k2) * (k1 + k2))
            end if
            if ((bw_zu_lo + bw_hv1) - (z_curr(i+1) + bw_hv2) - sf2 * bw_dx - bw_he >= 0.0d0) then
              if (params%reduce_inertia) then
                z_curr(i) = bw_zu_lo
              else
                sf2 = max(0.0002d0, (xs(i)%z_min - xs(i+1)%z_min) / bw_dx)
                z_curr(i) = max(bw_zu_lo, find_normal_wse(xs(i), xsec_val, q_curr(i), sf2))
              end if
            else
              bw_zu_hi = max(bw_zu_lo + 10.0d0, xs(i)%z_max + 20.0d0)
              do bw_it = 1, 28
                bw_zu_mid = 0.5d0 * (bw_zu_lo + bw_zu_hi)
                call interp_htab(xs(i), xsec_val, bw_zu_mid, area1, k1, tw1, ac1, bt1, bw_alpha1)
                call interp_htab_parts(xs(i), xsec_val, bw_zu_mid, bw_al, bw_ac, bw_ar, bw_kl1, bw_kc1, bw_kr1)
                bw_dx = max(1.0d0, ((bw_kl1 + bw_kl + bw_kr1 + bw_kr)*xs(i)%len_ob + (bw_kc1 + bw_kc)*xs(i)%len_ch) / &
                        max(1.0d-6, bw_kl1 + bw_kc1 + bw_kr1 + bw_kl + bw_kc + bw_kr))
                bw_hv1 = min(2.0d0, bw_alpha1 * (q_curr(i) / max(0.5d0, area1)) ** 2 / (2.0d0 * g))
                bw_he = merge(xs(i)%contr * (bw_hv2 - bw_hv1), xs(i)%expan * (bw_hv1 - bw_hv2), bw_hv2 >= bw_hv1)
                if (params%fric_method == 2) then
                  sf2 = 0.5d0 * (q_curr(i) * abs(q_curr(i)) / max(1.0d0, k1 * k1) + &
                                 q_curr(i+1) * abs(q_curr(i+1)) / max(1.0d0, k2 * k2))
                else
                  sf2 = bw_qs * abs(bw_qs) / max(1.0d0, 0.25d0 * (k1 + k2) * (k1 + k2))
                end if
                if ((bw_zu_mid + bw_hv1) - (z_curr(i+1) + bw_hv2) - sf2 * bw_dx - bw_he < 0.0d0) then
                  bw_zu_lo = bw_zu_mid
                else
                  bw_zu_hi = bw_zu_mid
                end if
              end do
              z_curr(i) = 0.5d0 * (bw_zu_lo + bw_zu_hi)
            end if
          end if
        end do backwater
      end do
    end do
    do i = 1, nxs
      xs(i)%z_init = z_curr(i)
    end do
    z_prev = z_curr; q_prev = q_curr

    vol_start_1d = reach_storage()
    vol_start_sa = 0.0d0
    do i = 1, nsa
      call sa_vol_area(sa(i), ve_val, sa(i)%z_curr, area1, tw1)
      vol_start_sa = vol_start_sa + area1
    end do

    base_dt = max(1.0d0, params%dt_sec)
    dt = base_dt
    call output_grid(params%total_sec, params%out_dt_sec, base_dt, duration_sec, output_dt, out_stride, n_steps, n_out)
    nw = max(0, params%n_warmup)
    previous_dt = 0.0d0

    allocate(out_time(n_out), out_dt(n_out), out_ts19(n_out), out_ts22(n_out))
    allocate(out_ws(nxs, n_out), out_q(nxs, n_out), out_qlat(nxs, n_out), out_qcum(nxs, n_out))
    allocate(out_vc(nxs, n_out), out_vt(nxs, n_out))
    if (nsa > 0) allocate(out_sa_ws(nsa, n_out), out_sa_q(nsa, n_out))
    allocate(iter_blk(2, n_steps + 1), iter_err(2, n_steps + 1), xs_only_str(nxs))

    q_cum = 0.0d0

    nunk = 2 * nxs + nsa
    allocate(Jmat(nunk, nunk), Rvec(nunk), dx_vec(nunk))
    allocate(z_try(nxs), q_try(nxs), zsa_try(max(1, nsa)))
    allocate(z_best(nxs), q_best(nxs), zsa_best(max(1, nsa)))
#ifdef RAS_WITH_SEDIMENT
    allocate(xs_z_min_arr(nxs), xs_len_ch_arr(nxs), tw_init_arr(nxs))
    allocate(area_s(nxs), ac_s(nxs), tw_s(nxs), conv_s(nxs), q_lat_div(nxs), z_bed_shift_arr(nxs))
    do i = 1, nxs
      xs_z_min_arr(i) = xs(i)%z_min
      xs_len_ch_arr(i) = xs(i)%len_ch
      call interp_htab(xs(i), xsec_val, z_curr(i), area1, k1, tw1, ac1, bt1)
      tw_init_arr(i) = tw1
    end do
    z_bed_shift_arr = 0.0d0
    call sed_1d_init(fid, nxs, n_out, xs_riv, xs_rch, xs_rs, xs_z_min_arr, &
                     z_curr, tw_init_arr, sed_cfg, sed1d)
#endif

    flux_in_us = 0.0d0; flux_out_ds = 0.0d0; flux_gw = 0.0d0; flux_lat = 0.0d0
    boundary_in = 0.0d0; boundary_out = 0.0d0; flux_diversion = 0.0d0

    open(newunit=iu_bco, file=trim(bco_path), status='replace', action='write', iostat=ios_bco)
    if (ios_bco == 0) then
      write(iu_bco, '(A)') '  RiverWorkbench Unsteady Flow Simulation'
      write(iu_bco, '(A,A)') '  Project: ', trim(params%proj_title)
      write(iu_bco, '(A,A)') '  Plan   : ', trim(params%plan_title)
      write(iu_bco, '(A,I6,A,I4,A,I4)') '  Cross Sections=', nxs, ' Reaches=', nreach, ' StorageAreas=', nsa
    end if

    out_idx = 1
    out_time(1) = 0.0d0; out_dt(1) = real(dt, c_float)
    call format_ras_timestamp(params%start_jdn, out_ts19(1), out_ts22(1))
    if (nw == 0) then
      do i = 1, nxs
        call interp_htab(xs(i), xsec_val, z_curr(i), area1, k1, tw1, ac1, bt1)
        out_ws(i, 1) = real(z_curr(i), c_float); out_q(i, 1) = real(q_curr(i), c_float)
        out_qlat(i, 1) = 0.0_c_float; out_qcum(i, 1) = 0.0d0
        out_vc(i, 1) = real(q_curr(i) / max(0.05d0, ac1), c_float)
        out_vt(i, 1) = real(q_curr(i) / max(0.05d0, area1), c_float)
        call record_extrema(i, 0.0d0, ac1)
      end do
      do i = 1, nsa
        out_sa_ws(i, 1) = real(sa(i)%z_curr, c_float); out_sa_q(i, 1) = 0.0_c_float
      end do
#ifdef RAS_WITH_SEDIMENT
      do i = 1, nxs
        call interp_htab(xs(i), xsec_val, z_curr(i), area_s(i), conv_s(i), tw_s(i), ac_s(i), bt1)
      end do
      call sed_1d_record_out(sed1d, nxs, z_curr, q_curr, area_s, ac_s)
#endif
    end if

    ! Time Stepping
    ! For a navigation sluice discharging along the spillway apron, the
    ! unsteady free-flow equation uses head above the sill. Keep the initial
    ! opening from the backwater calculation when switching to routing.
    do gi_k = 1, ngg
      i = ggs(gi_k)%str_idx
      if (i < 1 .or. i > nst) cycle
      if (str_nd_idx(i) == 0 .or. ggs(gi_k)%method /= 1) cycle
      k = strs(i)%xs_us
      if (k < 1 .or. k >= nxs) cycle
      ggs(gi_k)%sill_head = z_curr(k+1) - ggs(gi_k)%invert <= 0.67d0 * (z_curr(k) - ggs(gi_k)%invert)
    end do
    require_convergence = params%reduce_inertia
#ifdef RAS_WITH_SEDIMENT
    require_convergence = require_convergence .or. sed1d%active
#endif
    do step = 1 - nw, n_steps
      if (step <= 0) then
        t_curr = 0.0d0; theta_cur = max(0.6d0, params%theta_warmup)
        if (nw > 0) then
          ! HEC-RAS UNET warmup ramp for lateral / SA connections (0 -> 0.25 over first 40%, 0.25 -> 1 over 40%-70%, 1 over final 30%)
          wf = dble(step + nw) / dble(nw)
          if (wf <= 0.40d0) then
            warmup_ramp = 0.25d0 * (wf / 0.40d0)
          else if (wf <= 0.70d0) then
            warmup_ramp = 0.25d0 + 0.75d0 * ((wf - 0.40d0) / 0.30d0)
          else
            warmup_ramp = 1.0d0
          end if
        else
          warmup_ramp = 1.0d0
        end if
      else
        if (step > 1) previous_dt = dt
        call integration_step(step, out_stride, base_dt, duration_sec, output_dt, t_curr, dt)
        theta_cur = max(0.6d0, params%theta)
        warmup_ramp = 1.0d0
      end if

      ! Use the same opening in the reach and storage residuals throughout
      ! the nonlinear solve. Rules may supersede a prescribed opening.
      do gi_k = 1, ngg
        i = ggs(gi_k)%str_idx
        if (i < 1 .or. i > nst) cycle
        if (strs(i)%kind /= 2 .or. strs(i)%sa_idx < 1) cycle
        k = ggs(gi_k)%bc_idx
        if (k < 1 .or. k > nbc) cycle
        ggs(gi_k)%use_ctrl_open = .true.
        ggs(gi_k)%ctrl_open = eval_ts(bcs(k), t_curr)
      end do

      ! Hold initial openings during warmup. Apply flow controls at the
      ! beginning of the step, with gate motion limited over the actual dt.
      do nd_i = 1, n_nd
        if (step <= 0) exit
        associate (dam => nav_dams(nd_i))
          bw_str_i = dam%str_idx
          if (bw_str_i < 1 .or. bw_str_i > nst) cycle
          i = strs(bw_str_i)%xs_us
          if (i < 1 .or. i >= nxs) cycle
          nd_begin = t_curr - dt
          nd_clock = anint(modulo(params%start_jdn + 0.5d0, 1.0d0) * 86400.0d0) + nd_begin
          nd_clock = modulo(nd_clock - dam%initial_sec, max(1.0d0, dam%interval_sec))
          nd_due = nd_clock == 0.0d0 .or. nd_clock < previous_dt
          ctrl_xs = i
          if (dam%has_hp_cp .and. dam%hinge_xs > 0) ctrl_xs = dam%hinge_xs
          nd_rapid = dam%has_hp_cp .and. (z_curr(ctrl_xs) > dam%hp_z(3) .or. z_curr(ctrl_xs) < dam%hp_z(7))
          if (dam%has_min_cp) then
            nd_rapid = nd_rapid .or. z_curr(i) < dam%min_z(7)
            if (.not. dam%has_hp_cp) nd_rapid = nd_rapid .or. z_curr(i) > dam%min_z(3)
          end if
          if (dam%has_max_cp) then
            nd_rapid = nd_rapid .or. z_curr(i) > dam%max_z(3) .or. &
                       (z_curr(i) > dam%max_z(4) .and. dam%previous_pool <= dam%max_z(4))
          end if
          ! Use a time-weighted hinge discharge between decisions. A single
          ! sample at the end of an interval can be dominated by the gate wave.
          nd_elapsed = nd_begin - dam%last_change
          nd_mean_flow = q_curr(ctrl_xs)
          if (nd_elapsed > 0.0d0) nd_mean_flow = dam%hinge_volume / nd_elapsed
          new_setting = (nd_due .or. nd_rapid) .and. (nd_elapsed >= dam%rapid_sec .or. (step == 1 .and. nd_due))
          if (new_setting) then
            nd_monitor = q_curr(ctrl_xs)
            if (dam%monitor_xs > 0) nd_monitor = q_curr(dam%monitor_xs)
            nd_hinge = dam%has_hp_cp
            nd_q_des = huge(nd_q_des)
            if (nd_hinge) then
              nd_q_des = navigation_flow(z_curr(ctrl_xs), dam%hp_z, nd_mean_flow, nd_monitor)
              if (motion(nd_i)%limit > 0.0d0 .and. z_curr(ctrl_xs) < dam%hp_z(6)) then
                ! During pool recovery a mean that includes the opening surge
                ! overestimates release. Use the local discharge and the
                ! low-flow control point supplied by the plan.
                nd_q_des = navigation_flow(z_curr(ctrl_xs), dam%hp_z, q_curr(i), nd_monitor)
                nd_q_des = max(dam%hp_z(15), nd_q_des)
              end if
              if (z_curr(ctrl_xs) > dam%hp_z(4)) nd_q_des = max(nd_q_des, nd_mean_flow * dam%hp_z(12))
            end if
            if (dam%has_min_cp) then
              nd_pool = navigation_flow(z_curr(i), dam%min_z, q_curr(i), nd_monitor)
              if (nd_pool < nd_q_des) nd_hinge = .false.
              nd_q_des = min(nd_q_des, nd_pool)
            end if
            if (dam%has_max_cp .and. z_curr(i) > dam%max_z(4)) then
              nd_pool = navigation_flow(z_curr(i), dam%max_z, max(q_curr(i), nd_mean_flow), max(nd_monitor, nd_mean_flow))
              if (nd_pool > nd_q_des) nd_hinge = .false.
              nd_q_des = max(nd_q_des, nd_pool)
            end if
            nd_z_tgt = z_curr(i)
            if (nd_hinge .and. allocated(dam%limits)) nd_z_tgt = navigation_head(nd_z_tgt, nd_q_des, dam%limits)
            nd_b_tgt = solve_navdam_opening(strs(bw_str_i), bw_str_i, max(nd_z_tgt, z_curr(i+1) + 1.0d-3), &
                       z_curr(i+1), nd_q_des, xs(i), xs(i+1), xsec_val, prof_sta, prof_elev, &
                       ggs, ngg, cgs, ncg, bcs, t_curr, g, phi_u, dam%max_open)
            dam%last_change = nd_begin
            dam%previous_pool = z_curr(i)
            dam%hinge_volume = 0.0d0
            motion(nd_i)%requested = nd_b_tgt
            motion(nd_i)%discharge = nd_q_des
          end if
          if (motion(nd_i)%limit > 0.0d0) then
            call advance_overflow(dam, motion(nd_i), dt, q_curr(i), step > 1 .and. .not. new_setting)
            call set_navigation_opening(ggs, ngg, bw_str_i, dam%cur_open, dam%max_open)
          else if (new_setting) then
            dam%cur_open = max(dam%cur_open - dam%close_rate * dt / 60.0d0, &
                               min(dam%cur_open + dam%open_rate * dt / 60.0d0, nd_b_tgt))
            dam%cur_open = max(dam%min_open, dam%cur_open)
            call set_navigation_opening(ggs, ngg, bw_str_i, dam%cur_open, dam%max_open)
          end if
          dam%hinge_volume = dam%hinge_volume + dt * q_curr(ctrl_xs)
        end associate
      end do

      ! U2 Rule-controlled gates & 1D pump stations
      if (step > 0 .and. (n_rset > 0 .or. n_rg > 0 .or. n_ps1d > 0)) then
        call eval_rules_and_pumps_1d(n_rset, rsets, n_rg, rgates, n_ps1d, pumps_1d, nxs, z_curr, q_curr, &
#ifdef RAS_WITH_SEDIMENT
                                     ggs, ngg, params%start_jdn, t_curr, dt, .false., sed1d%conc_tot_mgl)
#else
                                     ggs, ngg, params%start_jdn, t_curr, dt, .false.)
#endif
      end if

      z_try = z_curr; q_try = q_curr
      do i = 1, nsa; zsa_try(i) = sa(i)%z_curr; end do
      z_best = z_try; q_best = q_try; zsa_best = zsa_try
      best_err = 1.0d30; prev_max_dz = 1.0d30
      prev_worst_i = 0; prev_worst_dz = 0.0d0
      step_relax = 1.0d0

      do it = 1, max(1, params%max_iter)
        call assemble_preissmann_exact(nxs, nreach, nsa, nst, ngw, nbc, njunc, xs, xsec_val, sa, ve_val, &
             strs, prof_sta, prof_elev, ggs, ngg, cgs, ncg, params%fric_method, gws, gw_xs_us, gw_xs_ds, lat_xs, xs_covered, reach_of_xs, &
             icsu, icsd, iustyp, idstyp, end_us, end_ds, &
             xs_bc_kind, xs_bc_idx, bcs, z_curr, q_curr, z_try, q_try, zsa_try, &
             t_curr, dt, theta_cur, warmup_ramp, g, Jmat, Rvec, &
             n_ps1d, pumps_1d, params%use_modpuls, n_mp, modpuls_rcs, xs_mp_idx, &
             params%reduce_inertia, params%froude_limit, params%froude_power)

        dx_vec = -Rvec
        call solve_linear_dense(nunk, Jmat, dx_vec)
        if (.not. all(ieee_is_finite(dx_vec))) then
          err_flag = -2
          exit
        end if

        max_dz_raw = 0.0d0; worst_i = 0; worst_dz = 0.0d0
        do i = 1, nxs
          dz = max(-2.0d0, min(2.0d0, dx_vec(2*i - 1)))
          if (abs(dz) > max_dz_raw) then
            max_dz_raw = abs(dz); worst_i = i; worst_dz = dz
          end if
        end do
        do i = 1, nsa
          dz = max(-2.0d0, min(2.0d0, dx_vec(2*nxs + i)))
          if (abs(dz) > max_dz_raw) then
            max_dz_raw = abs(dz); worst_i = nxs + i; worst_dz = dz
          end if
        end do

        ! Oscillation-damped Newton relaxation across piecewise-linear HTAB / ineffective-flow kinks
        if (it >= 4) then
          if (max_dz_raw > 0.90d0 * prev_max_dz .or. &
              (worst_i == prev_worst_i .and. worst_dz * prev_worst_dz < 0.0d0)) then
            step_relax = max(0.25d0, 0.5d0 * step_relax)
          else if (max_dz_raw < 0.50d0 * prev_max_dz) then
            step_relax = min(1.0d0, 1.5d0 * step_relax)
          end if
        end if
        prev_max_dz = max_dz_raw; prev_worst_i = worst_i; prev_worst_dz = worst_dz

        max_dz = 0.0d0
        do i = 1, nxs
          dz = step_relax * max(-2.0d0, min(2.0d0, dx_vec(2*i - 1)))
          dq = step_relax * dx_vec(2*i)
#ifdef RAS_WITH_SEDIMENT
          z_try(i) = max(xs(i)%z_min + xs(i)%z_bed_shift + 0.02d0, z_try(i) + dz)
#else
          z_try(i) = max(xs(i)%z_min + 0.02d0, z_try(i) + dz)
#endif
          q_try(i) = q_try(i) + dq
          max_dz = max(max_dz, abs(dz))
        end do
        do i = 1, nsa
          dz = step_relax * max(-2.0d0, min(2.0d0, dx_vec(2*nxs + i)))
          zsa_try(i) = max(sa(i)%min_elev, zsa_try(i) + dz)
          max_dz = max(max_dz, abs(dz))
        end do
        if (max_dz_raw < best_err) then
          best_err = max_dz_raw
          z_best = z_try; q_best = q_try; zsa_best = zsa_try
        end if
        if (max_dz_raw < params%dz_tol) then
          max_dz = max_dz_raw
          exit
        end if
      end do
      ! Mixed-flow inertia and mobile beds depend on the last converged
      ! solution. Do not advance them with an invalid hydraulic state.
      if (err_flag /= 0 .or. (require_convergence .and. step >= 0 .and. it > max(1, params%max_iter))) then
        err_flag = -2
        write(*, '(A,F0.3)') 'UNSTEADY_NONCONVERGENCE_SECONDS=', t_curr
        if (ios_bco == 0) then
          write(iu_bco, '(A,F0.3,A,I0)') 'Hydraulic convergence failed at ', t_curr, ' s, step ', step
          close(iu_bco)
        end if
        return
      end if
      if (max_dz_raw >= params%dz_tol .and. best_err < max_dz_raw) then
        z_try = z_best; q_try = q_best; zsa_try = zsa_best
        max_dz = best_err
      end if

      z_prev = z_curr; q_prev = q_curr
      z_curr = z_try;  q_curr = q_try
      do i = 1, nsa
        sa(i)%z_prev = sa(i)%z_curr
        sa(i)%z_curr = zsa_try(i)
      end do

      if (step == 0) then
        vol_start_1d = reach_storage()
        vol_start_sa = 0.0d0
        do i = 1, nsa
          call sa_vol_area(sa(i), ve_val, sa(i)%z_curr, area1, tw1)
          vol_start_sa = vol_start_sa + area1
        end do
        do i = 1, nxs
          call interp_htab(xs(i), xsec_val, z_curr(i), area1, k1, tw1, ac1, bt1)
          out_ws(i, 1) = real(z_curr(i), c_float); out_q(i, 1) = real(q_curr(i), c_float)
          out_qlat(i, 1) = 0.0_c_float; out_qcum(i, 1) = 0.0d0
          out_vc(i, 1) = real(q_curr(i) / max(0.05d0, ac1), c_float)
          out_vt(i, 1) = real(q_curr(i) / max(0.05d0, area1), c_float)
          call record_extrema(i, 0.0d0, ac1)
        end do
        do i = 1, nsa
          out_sa_ws(i, 1) = real(sa(i)%z_curr, c_float); out_sa_q(i, 1) = 0.0_c_float
        end do
#ifdef RAS_WITH_SEDIMENT
        if (nw > 0) then
          sed1d%out_count = 0
          do i = 1, nxs
            call interp_htab(xs(i), xsec_val, z_curr(i), area_s(i), conv_s(i), tw_s(i), ac_s(i), bt1)
          end do
          call sed_1d_record_out(sed1d, nxs, z_curr, q_curr, area_s, ac_s)
        end if
#endif
      end if

      if (step > 0) then
        max_wse_err_global = max(max_wse_err_global, max_dz)
        iter_blk(1, step) = min(it, max(1, params%max_iter)); iter_blk(2, step) = 0
        iter_err(1, step) = real(max_dz, c_float); iter_err(2, step) = 0.0_c_float

#ifdef RAS_WITH_SEDIMENT
        q_lat_div = 0.0d0
#endif
        do i = 1, nxs
          q_cum(i) = q_cum(i) + q_curr(i) * dt / params%vol_div
          call interp_htab(xs(i), xsec_val, z_curr(i), area1, k1, tw1, ac1, bt1)
#ifdef RAS_WITH_SEDIMENT
          area_s(i) = area1; conv_s(i) = k1; tw_s(i) = tw1; ac_s(i) = ac1
          if (.not. sed1d%active) call record_extrema(i, t_curr, ac1)
#else
          call record_extrema(i, t_curr, ac1)
#endif
        end do

#ifdef RAS_WITH_SEDIMENT
        if (sed1d%active) then
          do k = 1, nst
            if (strs(k)%kind == 2 .and. strs(k)%xs_us >= 1 .and. strs(k)%xs_us <= nxs) then
              i = strs(k)%xs_us
              if (strs(k)%sa_idx >= 1 .and. strs(k)%sa_idx <= nsa) then
                tail_stage = sa(strs(k)%sa_idx)%z_curr
                do j = i, min(nxs - 1, max(i, strs(k)%xs_end))
                  q_g_lat = lateral_struct_cell_q(j, strs(k), k, xs, z_curr, tail_stage, &
                                                  prof_sta, prof_elev, cgs, ncg, g, phi_u, ggs(:ngg))
                  q_lat_div(j) = q_lat_div(j) + max(0.0d0, q_g_lat)
                end do
              else if (strs(k)%has_lateral_gate) then
                tail_stage = strs(k)%lowest_invert
                q_g_lat = weir_flow_profile_sub(z_curr(i), z_curr(min(nxs,i+1)), tail_stage, strs(k), prof_sta, prof_elev)
                q_g_lat = q_g_lat + lateral_gate_flow(z_curr(i), tail_stage, k, ggs, ngg, g)
                q_lat_div(i) = q_lat_div(i) + max(0.0d0, q_g_lat)
                flux_diversion = flux_diversion + q_g_lat * dt
                call account_boundary(-q_g_lat * dt)
              end if
            end if
          end do
          call sed_1d_step(sed1d, sed_cfg, params, nxs, nreach, icsu, icsd, reach_of_xs, &
                           xs_riv, xs_rch, xs_rs, xs_len_ch_arr, z_curr, q_curr, &
                           area_s, ac_s, tw_s, conv_s, q_lat_div, dt, t_curr, z_bed_shift_arr)
          do i = 1, nxs
            ! The hydraulic table uses relative stage. Moving the bed alone
            ! would add or remove water before the next continuity solve.
            if (xs_bc_kind(i) /= BC_STAGE) then
              z_curr(i) = z_curr(i) + (z_bed_shift_arr(i) - xs(i)%z_bed_shift)
            end if
            xs(i)%z_bed_shift = z_bed_shift_arr(i)
            call interp_htab(xs(i), xsec_val, z_curr(i), area_s(i), k1, tw1, ac_s(i), bt1)
            call record_extrema(i, t_curr, ac_s(i))
          end do
        end if
#endif

        do r = 1, nreach
          if (iustyp(r) == 0) then
            i = icsu(r)
            step_volume = (theta_cur * q_curr(i) + (1.0d0 - theta_cur) * q_prev(i)) * dt
            flux_in_us = flux_in_us + step_volume
            call account_boundary(step_volume)
          end if
          if (idstyp(r) == 0) then
            i = icsd(r)
            step_volume = (theta_cur * q_curr(i) + (1.0d0 - theta_cur) * q_prev(i)) * dt
            flux_out_ds = flux_out_ds + step_volume
            call account_boundary(-step_volume)
          end if
        end do
        ! Use the same end-of-step lateral flux as the continuity equation.
        do k = 1, nbc
          if (lat_xs(k) == 0) cycle
          step_volume = eval_ts(bcs(k), t_curr) * dt
          flux_lat = flux_lat + step_volume
          call account_boundary(step_volume)
        end do
        do i = 1, ngw
          z_gw = eval_gw_ts(gws(i), t_curr)
          if (gws(i)%xs_us == 0 .and. gws(i)%sa_idx >= 1 .and. gws(i)%sa_idx <= nsa) then
            if (sa(gws(i)%sa_idx)%z_curr > sa(gws(i)%sa_idx)%min_elev + 1.0d-4 .or. &
                z_gw > sa(gws(i)%sa_idx)%min_elev) then
              call sa_vol_area(sa(gws(i)%sa_idx), ve_val, sa(gws(i)%sa_idx)%z_curr, area1, tw1)
              step_volume = (gws(i)%coeff / 3600.0d0) * tw1 * &
                        (max(z_gw, sa(gws(i)%sa_idx)%min_elev - max(1.0d0, dble(gws(i)%kind))) - &
                         sa(gws(i)%sa_idx)%z_curr) / max(1.0d0, dble(gws(i)%kind)) * dt
              flux_gw = flux_gw + step_volume
              call account_boundary(step_volume)
            end if
          else if (gw_xs_us(i) > 0 .and. gw_xs_ds(i) > gw_xs_us(i)) then
            do k = gw_xs_us(i), gw_xs_ds(i) - 1
              area1 = gw_xs_contact(xs(k),   xsec_val, z_curr(k),   z_gw)
              area2 = gw_xs_contact(xs(k+1), xsec_val, z_curr(k+1), z_gw)
              if (.not. storage_cell(k)) cycle
              step_volume = -(gws(i)%coeff / 3600.0d0) * &
                        (0.5d0 * (area1 + area2) * max(1.0d0, xs(k)%len_ch)) / &
                        max(1.0d0, dble(gws(i)%kind)) * dt
              flux_gw = flux_gw + step_volume
              call account_boundary(step_volume)
            end do
          end if
        end do

        if (mod(step, out_stride) == 0 .or. step == n_steps) then
          out_idx = out_idx + 1
          out_time(out_idx) = t_curr / 86400.0d0
          out_dt(out_idx)   = real(dt, c_float)
          call format_ras_timestamp(params%start_jdn + t_curr / 86400.0d0, out_ts19(out_idx), out_ts22(out_idx))
          do i = 1, nxs
            call interp_htab(xs(i), xsec_val, z_curr(i), area1, k1, tw1, ac1, bt1)
            out_ws(i, out_idx) = real(z_curr(i), c_float); out_q(i, out_idx) = real(q_curr(i), c_float)
            out_qlat(i, out_idx) = 0.0_c_float; out_qcum(i, out_idx) = q_cum(i)
            out_vc(i, out_idx) = real(q_curr(i) / max(0.05d0, ac1), c_float)
            out_vt(i, out_idx) = real(q_curr(i) / max(0.05d0, area1), c_float)
          end do
          do i = 1, nsa
            out_sa_ws(i, out_idx) = real(sa(i)%z_curr, c_float)
            call sa_vol_area(sa(i), ve_val, sa(i)%z_curr, area1, tw1)
            call sa_vol_area(sa(i), ve_val, sa(i)%z_prev, area2, tw2)
            out_sa_q(i, out_idx) = real((area1 - area2) / dt, c_float)
          end do
#ifdef RAS_WITH_SEDIMENT
          call sed_1d_record_out(sed1d, nxs, z_curr, q_curr, area_s, ac_s)
#endif
        end if
      end if
    end do

    vol_end_1d = reach_storage()
    vol_end_sa = 0.0d0
    do i = 1, nsa
      call sa_vol_area(sa(i), ve_val, sa(i)%z_curr, area1, tw1)
      vol_end_sa = vol_end_sa + area1
    end do

    err_vol = (vol_end_1d + vol_end_sa) - (vol_start_1d + vol_start_sa) - (boundary_in - boundary_out)
    err_pct = 100.0d0 * err_vol / max(1.0d0, vol_start_1d + vol_start_sa + boundary_in)
    call cpu_time(t_end_cpu)

    if (ios_bco == 0) then
      write(iu_bco, '(A,F12.3)') '  Total Boundary Flux In  : ', boundary_in / params%vol_div
      write(iu_bco, '(A,F12.3)') '  Total Boundary Flux Out : ', boundary_out / params%vol_div
      write(iu_bco, '(A,F12.3)') '  Net Lateral Hydrographs : ', flux_lat / params%vol_div
      write(iu_bco, '(A,F12.3)') '  Starting Volume         : ', (vol_start_1d + vol_start_sa) / params%vol_div
      write(iu_bco, '(A,F12.3)') '  Ending Volume           : ', (vol_end_1d + vol_end_sa) / params%vol_div
      write(iu_bco, '(A,F12.4)') '  Mass Balance Error (%)  : ', err_pct
      close(iu_bco)
    end if

    open(newunit=iu_ic, file=trim(ic_path), status='replace', action='write', iostat=ios_ic)
    if (ios_ic == 0) then
      write(iu_ic, '(A)') 'Initial Conditions Output File'
      write(iu_ic, '(A,I6,A,I6)') 'NXS=', nxs, ' NSA=', nsa
      do i = 1, nxs; write(iu_ic, '(I6,2F14.4)') i, z_curr(i), q_curr(i); end do
      do i = 1, nsa; write(iu_ic, '(I6,F14.4,2X,A)') i, sa(i)%z_curr, trim(sa(i)%name); end do
      close(iu_ic)
    end if

    ! Write HDF5 Results
    do i = 1, nxs
      xs_only_str(i) = trim(xs_riv(i))//' '//trim(xs_rch(i))//' '//trim(xs_rs(i))
    end do

    rc = h5_ensure_grp(fid, 'Results/Unsteady/Summary')
    rc = h5_ensure_grp(fid, 'Results/Unsteady/Geometry Info')
    rc = h5_ensure_grp(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Cross Sections')
    if (nsa > 0) rc = h5_ensure_grp(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Storage Areas')
    rc = h5_ensure_grp(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Summary Output/Cross Sections')
    rc = h5_ensure_grp(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Summary Output/Computation Block/Global')

    rc = h5_set_str(fid, 'Results/Unsteady', 'Program Name', 'HEC-RAS')
    rc = h5_set_str(fid, 'Results/Unsteady', 'Program Version', '7.0.2')
    rc = h5_set_str(fid, 'Results/Unsteady', 'Project File Name', trim(params%proj_name)//'.prj')
    rc = h5_set_str(fid, 'Results/Unsteady', 'Type of Run', 'Unsteady')
    rc = h5_set_str(fid, 'Results/Unsteady', 'Project Title', trim(params%proj_title))
    rc = h5_set_str(fid, 'Results/Unsteady', 'Plan Title', trim(params%plan_title))
    rc = h5_set_str(fid, 'Results/Unsteady', 'Short ID', trim(params%short_id))
    rc = h5_set_str(fid, 'Results/Unsteady', 'Simulation Time Window', trim(params%start_str)//' to '//trim(params%end_str))

    rc = h5_set_str(fid, 'Results/Unsteady/Summary', 'Solution', 'Unsteady Finished Successfully')
    rc = h5_set_str(fid, 'Results/Unsteady/Summary', 'Time Stamp Solution Went Unstable', 'Not Applicable')
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary', 'Maximum WSEL Error', max_wse_err_global)
    rc = h5_set_str(fid, 'Results/Unsteady/Summary', 'Run Time Window', trim(params%start_str)//' to '//trim(params%end_str))
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary', 'Computation Time Total', max(0.01d0, t_end_cpu - t_start_cpu))
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary', 'Computation Time DSS', 0.0d0)
    rc = h5_set_i32(fid, 'Results/Unsteady/Summary', 'Maximum number of cores', 1)

    rc = h5_ensure_grp(fid, 'Results/Unsteady/Summary/Volume Accounting')
    rc = h5_set_str(fid, 'Results/Unsteady/Summary/Volume Accounting', 'Vol Accounting in', &
                    merge('1000 m^3  ', 'Acre Feet ', params%is_si))
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting', 'Total Boundary Flux of Water In', boundary_in/params%vol_div)
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting', 'Total Boundary Flux of Water Out', boundary_out/params%vol_div)
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting', 'Volume Starting', (vol_start_1d+vol_start_sa)/params%vol_div)
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting', 'Volume Ending', (vol_end_1d+vol_end_sa)/params%vol_div)
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting', 'Error', err_vol/params%vol_div)
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting', 'Error Percent', err_pct)

    rc = h5_ensure_grp(fid, 'Results/Unsteady/Summary/Volume Accounting 1D')
    rc = h5_set_str(fid, 'Results/Unsteady/Summary/Volume Accounting 1D', 'Vol Accounting in', &
                    merge('1000 m^3  ', 'Acre Feet ', params%is_si))
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting 1D', 'Flow US In', flux_in_us/params%vol_div)
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting 1D', 'Flow DS Out', flux_out_ds/params%vol_div)
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting 1D', 'Lat Hydro', flux_lat/params%vol_div)
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting 1D', 'Diversions', flux_diversion/params%vol_div)
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting 1D', 'Groundwater', flux_gw/params%vol_div)
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting 1D', 'Reach Start 1D', vol_start_1d/params%vol_div)
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting 1D', 'Reach Final 1D', vol_end_1d/params%vol_div)
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting 1D', 'SA Starting', vol_start_sa/params%vol_div)
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting 1D', 'SA Final', vol_end_sa/params%vol_div)

    ! Keep reported lateral hydrographs aligned with their source section,
    ! including multiple inflows entering at the same location.
    do k = 1, nbc
      i = lat_xs(k)
      if (i <= 0 .or. i >= nxs) cycle
      do j = 1, out_idx
        out_qlat(i,j) = out_qlat(i,j) + real(eval_ts(bcs(k), out_time(j) * 86400.0d0), c_float)
      end do
    end do
    rc = h5_write_f64_1d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Time', out_idx, out_time)
    rc = h5_write_f32_1d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Time Step', out_idx, out_dt)
    rc = h5_write_str_1d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Time Date Stamp', out_idx, 19, out_ts19)
    rc = h5_write_str_1d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Time Date Stamp (ms)', out_idx, 22, out_ts22)

    rc = h5_write_res_xs_attrs(fid, 'Results/Unsteady/Geometry Info/Cross Section Attributes', &
         nxs, xs_riv, xs_rch, xs_rs, xs_name)
    rc = h5_write_str_1d(fid, 'Results/Unsteady/Geometry Info/Cross Section Only', nxs, 42, xs_only_str)

    rc = h5_write_res_xs_attrs(fid, &
         'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Cross Sections/Cross Section Attributes', &
         nxs, xs_riv, xs_rch, xs_rs, xs_name)
    if (rc /= 0) then
      err_flag = -1
      return
    end if
    rc = h5_write_str_1d(fid, &
         'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Cross Sections/Cross Section Only', &
         nxs, 42, xs_only_str)
    if (rc /= 0) then
      err_flag = -1
      return
    end if
    rc = h5_write_f32_2d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Cross Sections/Water Surface', &
         out_idx, nxs, out_ws)
    rc = h5_write_f32_2d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Cross Sections/Flow', &
         out_idx, nxs, out_q)
    rc = h5_write_f32_2d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Cross Sections/Flow Lateral', &
         out_idx, nxs, out_qlat)
    rc = h5_write_f64_2d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Cross Sections/Flow Volume Cumulative', &
         out_idx, nxs, out_qcum)
    rc = h5_write_f32_2d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Cross Sections/Velocity Channel', &
         out_idx, nxs, out_vc)
    rc = h5_write_f32_2d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Cross Sections/Velocity Total', &
         out_idx, nxs, out_vt)

    if (nsa > 0) then
      rc = h5_write_str_1d(fid, 'Results/Unsteady/Geometry Info/Storage Area(s)', nsa, 16, sa_names)
      rc = h5_write_f32_2d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Storage Areas/Water Surface', &
           out_idx, nsa, out_sa_ws)
      rc = h5_write_f32_2d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Storage Areas/Flow', &
           out_idx, nsa, out_sa_q)
    end if

    rc = h5_write_f32_2d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Summary Output/Cross Sections/Maximum Water Surface', &
         3, nxs, max_stage)
    rc = h5_write_f32_2d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Summary Output/Cross Sections/Minimum Water Surface', &
         3, nxs, min_stage)
    rc = h5_write_f32_2d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Summary Output/Cross Sections/Maximum Flow', &
         3, nxs, max_flow)
    rc = h5_write_f32_2d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Summary Output/Cross Sections/Minimum Flow', &
         3, nxs, min_flow)
    rc = h5_write_f32_2d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Summary Output/Cross Sections/Maximum Channel Velocity', &
         4, nxs, max_velocity)

    rc = h5_write_i32_2d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Summary Output/Computation Block/Global/1D Iterations', &
         n_steps, 2, iter_blk)
    rc = h5_write_f32_2d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Summary Output/Computation Block/Global/1D Iteration Error', &
         n_steps, 2, iter_err)

#ifdef RAS_WITH_SEDIMENT
    call sed_1d_write_hdf5(fid, sed1d, sed_cfg, params, xs_riv, xs_rch, &
                           out_idx, out_time(1:out_idx), out_ts19(1:out_idx), out_ts22(1:out_idx))
#endif

  contains
    ! Summary columns store the associated values at the extremum, then time in days.
    subroutine record_extrema(section, seconds, channel_area)
      integer, intent(in) :: section
      real(real64), intent(in) :: seconds, channel_area
      real(c_float) :: stage, flow, velocity, days
      stage = real(z_curr(section), c_float)
      flow = real(q_curr(section), c_float)
      velocity = real(q_curr(section) / max(0.05d0, channel_area), c_float)
      days = real(seconds / 86400.0d0, c_float)
      if (seconds == 0.0d0) then
        max_stage(section,:) = [stage, flow, days]
        min_stage(section,:) = [stage, flow, days]
        max_flow(section,:) = [flow, stage, days]
        min_flow(section,:) = [flow, stage, days]
        max_velocity(section,:) = [velocity, stage, flow, days]
        return
      end if
      if (stage > max_stage(section,1)) max_stage(section,:) = [stage, flow, days]
      if (stage < min_stage(section,1)) min_stage(section,:) = [stage, flow, days]
      if (flow > max_flow(section,1)) max_flow(section,:) = [flow, stage, days]
      if (flow < min_flow(section,1)) min_flow(section,:) = [flow, stage, days]
      if (velocity > max_velocity(section,1)) max_velocity(section,:) = [velocity, stage, flow, days]
    end subroutine record_extrema

    subroutine account_boundary(volume)
      real(real64), intent(in) :: volume
      boundary_in = boundary_in + max(0.0d0, volume)
      boundary_out = boundary_out + max(0.0d0, -volume)
    end subroutine account_boundary

    ! Integrate the same channel and overbank areas and lengths as eval_cell_2eq.
    real(real64) function reach_storage() result(volume)
      integer :: cell, section
      real(real64) :: stage, left_area, channel_area, right_area, kl, kc, kr
      volume = 0.0d0
      do cell = 1, nxs - 1
        if (.not. storage_cell(cell)) cycle
        do section = cell, cell + 1
          stage = z_curr(section)
          if (params%use_modpuls .and. xs_mp_idx(cell) > 0 .and. xs_mp_idx(cell+1) > 0) then
            stage = eval_modpuls_z(modpuls_rcs(xs_mp_idx(section)), q_curr(cell+1))
          end if
          call interp_htab_parts(xs(section), xsec_val, stage, left_area, channel_area, right_area, kl, kc, kr)
          volume = volume + 0.5d0 * ((left_area + right_area) * xs(cell)%len_ob + channel_area * xs(cell)%len_ch)
        end do
      end do
    end function reach_storage
  end subroutine run_unet1d

  subroutine assemble_preissmann_exact(nxs, nreach, nsa, nst, ngw, nbc, njunc, xs, xval, sa, ve_vals, &
       strs, prof_sta, prof_elev, ggs, ngg, cgs, ncg, fric_method, gws, gw_xs_us, gw_xs_ds, lat_xs, xs_covered, reach_of_xs, &
       icsu, icsd, iustyp, idstyp, end_us, end_ds, &
       xs_bc_kind, xs_bc_idx, bcs, z_n, q_n, z_c, q_c, zsa_c, &
       t_curr, dt, theta, warmup_ramp, g, Jmat, Rvec, &
       n_ps1d, pumps_1d, use_modpuls, n_mp, modpuls_rcs, xs_mp_idx, reduce_inertia, froude_limit, froude_power)
    integer, intent(in) :: nxs, nreach, nsa, nst, ngw, nbc, njunc, ngg, ncg, fric_method
    type(xs_geom_t), intent(in) :: xs(nxs)
    real(real64), intent(in) :: xval(:, :)
    type(sa_geom_t), intent(in) :: sa(max(1,nsa))
    real(real64), intent(in) :: ve_vals(:, :)
    type(struct_conn_t), intent(in) :: strs(max(1,nst))
    real(real64), intent(in) :: prof_sta(:), prof_elev(:)
    type(gate_grp_t), intent(in) :: ggs(max(1,ngg))
    type(culv_grp_t), intent(in) :: cgs(max(1,ncg))
    type(gw_link_t), intent(in) :: gws(MAX_GW)
    integer, intent(in) :: gw_xs_us(max(1,ngw)), gw_xs_ds(max(1,ngw)), lat_xs(max(1,nbc))
    logical, intent(in) :: xs_covered(nxs)
    integer, intent(in) :: reach_of_xs(nxs)
    integer(c_int32_t), intent(in) :: icsu(nreach), icsd(nreach), iustyp(nreach), idstyp(nreach)
    type(reach_end_t), intent(in) :: end_us(nreach), end_ds(nreach)
    integer, intent(in) :: xs_bc_kind(nxs), xs_bc_idx(nxs)
    type(hydro_bc_t), intent(in) :: bcs(MAX_BC)
    real(real64), intent(in) :: z_n(nxs), q_n(nxs), z_c(nxs), q_c(nxs), zsa_c(max(1,nsa))
    real(real64), intent(in) :: t_curr, dt, theta, warmup_ramp, g
    real(real64), intent(out) :: Jmat(2*nxs+nsa, 2*nxs+nsa), Rvec(2*nxs+nsa)
    integer, intent(in), optional :: n_ps1d, n_mp
    type(pump_sta_1d_t), intent(in), optional :: pumps_1d(:)
    logical, intent(in), optional :: use_modpuls
    type(modpuls_rc_t), intent(in), optional :: modpuls_rcs(:)
    integer, intent(in), optional :: xs_mp_idx(nxs)
    logical, intent(in) :: reduce_inertia
    real(real64), intent(in) :: froude_limit
    integer, intent(in) :: froude_power

    integer :: i, rr, kk, cc, xs_e, col_sa, nunk, junc_anchor_xs(max(1,njunc))
    integer :: n_ps_eff, n_mp_eff
    logical :: use_mp_eff
    real(real64) :: eps_z, eps_q, r1, r2, r_us, r_ds, rsa, phi_u
    logical :: is_end_xs(nxs), touches_sa(nxs), sa_seen(max(1,nsa)), xs_seen(nxs)
    real(real64), allocatable :: z_pert(:), q_pert(:), zsa_pert(:)

    n_ps_eff = 0
    if (present(n_ps1d) .and. present(pumps_1d)) n_ps_eff = n_ps1d
    use_mp_eff = .false.; n_mp_eff = 0
    if (present(use_modpuls) .and. present(n_mp) .and. present(modpuls_rcs) .and. present(xs_mp_idx)) then
      use_mp_eff = use_modpuls
      n_mp_eff = n_mp
    end if

    nunk = 2 * nxs + nsa
    phi_u = merge(1.0d0, 1.4859d0, g < 20.0d0)
    allocate(z_pert(nxs), q_pert(nxs), zsa_pert(max(1,nsa)))

    junc_anchor_xs = 0
    is_end_xs = .false.
    touches_sa = .false.
    do i = 1, nreach
      is_end_xs(icsu(i)) = .true.
      is_end_xs(icsd(i)) = .true.
      if (end_us(i)%junc_id > 0 .and. end_us(i)%is_junc_anchor) junc_anchor_xs(end_us(i)%junc_id) = icsu(i)
      if (end_ds(i)%junc_id > 0 .and. end_ds(i)%is_junc_anchor) junc_anchor_xs(end_ds(i)%junc_id) = icsd(i)
    end do
    do kk = 1, nst
      if (strs(kk)%kind == 2) then
        xs_e = max(strs(kk)%xs_us, strs(kk)%xs_end)
        if (strs(kk)%xs_us >= 1 .and. strs(kk)%xs_us <= nxs) then
          do cc = strs(kk)%xs_us, min(nxs, xs_e + 1)
            touches_sa(cc) = .true.
          end do
        end if
        if (strs(kk)%xs_ds >= 1 .and. strs(kk)%xs_ds <= nxs) touches_sa(strs(kk)%xs_ds) = .true.
      end if
    end do

    call eval_res(z_c, q_c, zsa_c, Rvec)
    eps_z = 1.0d-4; eps_q = 1.0d-2
    Jmat = 0.0d0

    z_pert = z_c; q_pert = q_c; zsa_pert = zsa_c
    do i = 1, nxs
      z_pert(i) = z_c(i) + eps_z
      call fill_xs_col(2*i - 1, eps_z)
      z_pert(i) = z_c(i)

      q_pert(i) = q_c(i) + eps_q
      call fill_xs_col(2*i, eps_q)
      q_pert(i) = q_c(i)
    end do
    do i = 1, nsa
      col_sa = 2*nxs + i
      zsa_pert(i) = zsa_c(i) + eps_z
      call eval_sa_eq(i, z_c, q_c, zsa_pert, rsa)
      Jmat(col_sa, col_sa) = (rsa - Rvec(col_sa)) / eps_z
      sa_seen = .false.
      sa_seen(i) = .true.
      xs_seen = .false.
      do kk = 1, nst
        if (strs(kk)%kind == 3 .and. (strs(kk)%sa_us == i .or. strs(kk)%sa_ds == i)) then
          rr = merge(strs(kk)%sa_ds, strs(kk)%sa_us, strs(kk)%sa_us == i)
          if (rr >= 1 .and. rr <= nsa) then
            if (.not. sa_seen(rr)) then
              sa_seen(rr) = .true.
              call eval_sa_eq(rr, z_c, q_c, zsa_pert, rsa)
              Jmat(2*nxs + rr, col_sa) = (rsa - Rvec(2*nxs + rr)) / eps_z
            end if
          end if
        else if (strs(kk)%kind == 2 .and. strs(kk)%sa_idx == i) then
          xs_e = max(strs(kk)%xs_us, strs(kk)%xs_end)
          do rr = strs(kk)%xs_us, min(nxs - 1, xs_e)
            if (rr >= 1 .and. rr <= nxs) then
              if (xs_covered(rr) .and. (.not. xs_seen(rr))) then
                if (rr < icsd(reach_of_xs(rr))) then
                  xs_seen(rr) = .true.
                  call eval_cell_2eq(rr, z_c, q_c, zsa_pert, r1, r2)
                  Jmat(2*rr - 1, col_sa) = (r1 - Rvec(2*rr - 1)) / eps_z
                  Jmat(2*rr,     col_sa) = (r2 - Rvec(2*rr))     / eps_z
                end if
              end if
            end if
          end do
        end if
      end do
      do rr = 1, nreach
        if (end_us(rr)%junc_id == -i .or. end_ds(rr)%junc_id == -i) then
          call eval_reach_ends(rr, z_c, q_c, zsa_pert, r_us, r_ds)
          Jmat(2*icsd(rr) - 1, col_sa) = (r_us - Rvec(2*icsd(rr) - 1)) / eps_z
          Jmat(2*icsd(rr),     col_sa) = (r_ds - Rvec(2*icsd(rr)))     / eps_z
        end if
      end do
      zsa_pert(i) = zsa_c(i)
    end do
    deallocate(z_pert, q_pert, zsa_pert)

  contains

    subroutine fill_xs_col(col, eps_v)
      integer, intent(in) :: col
      real(real64), intent(in) :: eps_v
      if (i > 1) then
        if (xs_covered(i-1)) then
          if (i - 1 < icsd(reach_of_xs(i-1))) then
            call eval_cell_2eq(i - 1, z_pert, q_pert, zsa_c, r1, r2)
            Jmat(2*(i-1)-1, col) = (r1 - Rvec(2*(i-1)-1)) / eps_v
            Jmat(2*(i-1),   col) = (r2 - Rvec(2*(i-1)))   / eps_v
          end if
        end if
      end if
      if (.not. xs_covered(i)) then
        Jmat(2*i - 1, col) = ((z_pert(i) - xs(i)%z_init) - Rvec(2*i - 1)) / eps_v
        Jmat(2*i,     col) = (q_pert(i) - Rvec(2*i)) / eps_v
      else if (i < icsd(reach_of_xs(i))) then
        call eval_cell_2eq(i, z_pert, q_pert, zsa_c, r1, r2)
        Jmat(2*i - 1, col) = (r1 - Rvec(2*i - 1)) / eps_v
        Jmat(2*i,     col) = (r2 - Rvec(2*i))     / eps_v
      end if
      if (is_end_xs(i)) then
        do rr = 1, nreach
          if (icsu(rr) == i .or. icsd(rr) == i .or. end_us(rr)%junc_id > 0 .or. end_ds(rr)%junc_id > 0) then
            call eval_reach_ends(rr, z_pert, q_pert, zsa_c, r_us, r_ds)
            Jmat(2*icsd(rr) - 1, col) = (r_us - Rvec(2*icsd(rr) - 1)) / eps_v
            Jmat(2*icsd(rr),     col) = (r_ds - Rvec(2*icsd(rr)))     / eps_v
          end if
        end do
      end if
      if (nsa > 0 .and. (is_end_xs(i) .or. touches_sa(i))) then
        sa_seen = .false.
        if (is_end_xs(i)) then
          do rr = 1, nreach
            if (icsd(rr) == i .and. end_ds(rr)%junc_id < 0 .and. -end_ds(rr)%junc_id <= nsa) sa_seen(-end_ds(rr)%junc_id) = .true.
            if (icsu(rr) == i .and. end_us(rr)%junc_id < 0 .and. -end_us(rr)%junc_id <= nsa) sa_seen(-end_us(rr)%junc_id) = .true.
          end do
        end if
        if (touches_sa(i)) then
          do kk = 1, nst
            xs_e = max(strs(kk)%xs_us, strs(kk)%xs_end)
            if (strs(kk)%kind == 2 .and. ((i >= strs(kk)%xs_us .and. i <= xs_e + 1) .or. strs(kk)%xs_ds == i)) then
              if (strs(kk)%sa_idx >= 1 .and. strs(kk)%sa_idx <= nsa) sa_seen(strs(kk)%sa_idx) = .true.
            end if
          end do
        end if
        do rr = 1, nsa
          if (sa_seen(rr)) then
            call eval_sa_eq(rr, z_pert, q_pert, zsa_c, rsa)
            Jmat(2*nxs + rr, col) = (rsa - Rvec(2*nxs + rr)) / eps_v
          end if
        end do
      end if
    end subroutine fill_xs_col

    real(real64) function junction_q_sum(jid, qv)
      integer, intent(in) :: jid
      real(real64), intent(in) :: qv(nxs)
      integer :: r_j
      junction_q_sum = 0.0d0
      do r_j = 1, nreach
        if (end_ds(r_j)%junc_id == jid) junction_q_sum = junction_q_sum + qv(icsd(r_j))
        if (end_us(r_j)%junc_id == jid) junction_q_sum = junction_q_sum - qv(icsu(r_j))
      end do
    end function junction_q_sum

    subroutine eval_cell_2eq(ii, zv, qv, zsav, r1, r2)
      integer, intent(in) :: ii
      real(real64), intent(in) :: zv(nxs), qv(nxs), zsav(max(1,nsa))
      real(real64), intent(out) :: r1, r2
      real(real64) :: ap1, ap2, kp1, kp2, tp1, tp2, acp1, acp2, bp1, bp2
      real(real64) :: ac1, ac2, kc1, kc2, tc1, tc2, acc1, acc2, bc1, bc2
      real(real64) :: sfp1, sfp2, sfc1, sfc2, sf_p, sf_c, dx, dx_f, a_avg, q_lat_i, q_w, z_gw
      real(real64) :: gwc1, gwc2, b_open, qp_sum, qc_sum, froude, inertia
      real(real64) :: al1, ach1, ar1, kl1, kch1, kr1, al2, ach2, ar2, kl2, kch2, kr2
      real(real64) :: alp1, achp1, arp1, alp2, achp2, arp2, v_curr_c, v_prev_c
      integer :: k2, str_i, gi
      logical :: is_inline_str

      is_inline_str = .false.; str_i = 0
      do k2 = 1, nst
        if ((strs(k2)%kind == 1 .or. strs(k2)%kind == 4 .or. strs(k2)%kind == 5) .and. &
            strs(k2)%xs_us == ii) then
          is_inline_str = .true.; str_i = k2; exit
        end if
      end do
      if (is_inline_str) then
        r1 = qv(ii+1) - qv(ii)
        q_w = inline_struct_q(strs(str_i), zv(ii), zv(ii+1), xs(ii), xs(ii+1), xval, &
                              prof_sta, prof_elev, ggs, ngg, cgs, ncg, str_i, bcs, t_curr, g, phi_u, qv(ii))
        if (strs(str_i)%kind == 1) then
          r2 = qv(ii) - q_w - 1.0d-2 * (zv(ii) - zv(ii+1))
        else
          r2 = qv(ii) - q_w - 1.0d-4 * (zv(ii) - zv(ii+1))
        end if
        return
      end if

      call interp_htab(xs(ii),   xval, z_n(ii),   ap1, kp1, tp1, acp1, bp1)
      call interp_htab(xs(ii+1), xval, z_n(ii+1), ap2, kp2, tp2, acp2, bp2)
      call interp_htab(xs(ii),   xval, zv(ii),    ac1, kc1, tc1, acc1, bc1)
      call interp_htab(xs(ii+1), xval, zv(ii+1),  ac2, kc2, tc2, acc2, bc2)
      call interp_htab_parts(xs(ii),   xval, z_n(ii),   alp1, achp1, arp1, kl1, kch1, kr1)
      call interp_htab_parts(xs(ii+1), xval, z_n(ii+1), alp2, achp2, arp2, kl2, kch2, kr2)
      v_prev_c = ((alp1 + alp2 + arp1 + arp2) * xs(ii)%len_ob + (achp1 + achp2) * xs(ii)%len_ch)
      call interp_htab_parts(xs(ii),   xval, zv(ii),    al1, ach1, ar1, kl1, kch1, kr1)
      call interp_htab_parts(xs(ii+1), xval, zv(ii+1),  al2, ach2, ar2, kl2, kch2, kr2)
      v_curr_c = ((al1 + al2 + ar1 + ar2) * xs(ii)%len_ob + (ach1 + ach2) * xs(ii)%len_ch)
      dx = max(1.0d0, xs(ii)%len_ch)
      dx_f = max(1.0d0, ((kl1 + kl2 + kr1 + kr2) * xs(ii)%len_ob + (kch1 + kch2) * xs(ii)%len_ch) / &
             max(1.0d-6, kl1 + kch1 + kr1 + kl2 + kch2 + kr2))

      q_lat_i = 0.0d0
      do k2 = 1, nst
#ifdef RAS_WITH_SEDIMENT
        if (strs(k2)%kind == 2 .and. strs(k2)%xs_us >= 1 .and. &
            ii >= strs(k2)%xs_us .and. ii <= max(strs(k2)%xs_us, strs(k2)%xs_end)) then
          if (strs(k2)%sa_idx >= 1) then
            q_lat_i = q_lat_i + warmup_ramp * lateral_struct_cell_q(ii, strs(k2), k2, xs, zv, &
                      zsav(strs(k2)%sa_idx), prof_sta, prof_elev, cgs, ncg, g, phi_u, ggs(:ngg))
          else if (strs(k2)%has_lateral_gate .and. ii == strs(k2)%xs_us) then
            q_lat_i = q_lat_i + warmup_ramp * (weir_flow_profile_sub(zv(ii), zv(ii+1), strs(k2)%lowest_invert, &
                      strs(k2), prof_sta, prof_elev) + &
                      lateral_gate_flow(zv(ii), strs(k2)%lowest_invert, k2, ggs, ngg, g))
          end if
        end if
#else
        if (strs(k2)%kind == 2 .and. strs(k2)%sa_idx >= 1 .and. strs(k2)%xs_us >= 1 .and. &
            ii >= strs(k2)%xs_us .and. ii <= max(strs(k2)%xs_us, strs(k2)%xs_end)) then
          q_lat_i = q_lat_i + warmup_ramp * lateral_struct_cell_q(ii, strs(k2), k2, xs, zv, &
                    zsav(strs(k2)%sa_idx), prof_sta, prof_elev, cgs, ncg, g, phi_u, ggs(:ngg))
        end if
#endif
      end do
      do k2 = 1, nbc
        if (bcs(k2)%kind == BC_LAT_INFLOW .and. lat_xs(k2) == ii) then
          q_lat_i = q_lat_i - eval_ts(bcs(k2), t_curr)
        end if
      end do
      do k2 = 1, ngw
        if (gw_xs_us(k2) > 0 .and. ii >= gw_xs_us(k2) .and. ii < gw_xs_ds(k2)) then
          z_gw = eval_gw_ts(gws(k2), t_curr)
          gwc1 = gw_xs_contact(xs(ii),   xval, zv(ii),   z_gw)
          gwc2 = gw_xs_contact(xs(ii+1), xval, zv(ii+1), z_gw)
          q_lat_i = q_lat_i + (gws(k2)%coeff / 3600.0d0) * (0.5d0 * (gwc1 + gwc2) * dx) / &
                    max(1.0d0, dble(gws(k2)%kind))
        end if
      end do
      if (n_ps_eff > 0) then
        do k2 = 1, n_ps_eff
          if (pumps_1d(k2)%xs_from >= 1 .and. pumps_1d(k2)%xs_from <= nxs .and. &
              pumps_1d(k2)%xs_to   >= 1 .and. pumps_1d(k2)%xs_to   <= nxs) then
            if (pumps_1d(k2)%xs_from == ii .or. pumps_1d(k2)%xs_to == ii) then
              q_w = eval_pump_1d_q(pumps_1d(k2), z_c(pumps_1d(k2)%xs_from), z_c(pumps_1d(k2)%xs_to))
              if (pumps_1d(k2)%xs_from == ii) q_lat_i = q_lat_i + q_w
              if (pumps_1d(k2)%xs_to   == ii) q_lat_i = q_lat_i - q_w
            end if
          end if
        end do
      end if

      r1 = 0.5d0 * (v_curr_c - v_prev_c) / dt &
           + theta * (qv(ii+1) - qv(ii)) + (1.0d0 - theta) * (q_n(ii+1) - q_n(ii)) + q_lat_i

      if (use_mp_eff .and. n_mp_eff > 0) then
        if (xs_mp_idx(ii) >= 1 .and. xs_mp_idx(ii) <= n_mp_eff) then
          ! Textbook HEC-RAS Modified Puls cell: storage S(O) evaluated at outflow Q_{i+1}
          ! for unconditionally monotone, dispersion-free hydrologic storage-outflow routing.
          if (ii + 1 <= nxs) then
            if (xs_mp_idx(ii + 1) >= 1 .and. xs_mp_idx(ii + 1) <= n_mp_eff) then
              call interp_htab_parts(xs(ii), xval, eval_modpuls_z(modpuls_rcs(xs_mp_idx(ii)), q_n(ii+1)), &
                                     alp1, achp1, arp1, kl1, kch1, kr1)
              call interp_htab_parts(xs(ii+1), xval, eval_modpuls_z(modpuls_rcs(xs_mp_idx(ii+1)), q_n(ii+1)), &
                                     alp2, achp2, arp2, kl2, kch2, kr2)
              v_prev_c = ((alp1 + alp2 + arp1 + arp2) * xs(ii)%len_ob + (achp1 + achp2) * xs(ii)%len_ch)
              call interp_htab_parts(xs(ii), xval, eval_modpuls_z(modpuls_rcs(xs_mp_idx(ii)), qv(ii+1)), &
                                     al1, ach1, ar1, kl1, kch1, kr1)
              call interp_htab_parts(xs(ii+1), xval, eval_modpuls_z(modpuls_rcs(xs_mp_idx(ii+1)), qv(ii+1)), &
                                     al2, ach2, ar2, kl2, kch2, kr2)
              v_curr_c = ((al1 + al2 + ar1 + ar2) * xs(ii)%len_ob + (ach1 + ach2) * xs(ii)%len_ch)
              r1 = 0.5d0 * (v_curr_c - v_prev_c) / dt &
                   + theta * (qv(ii+1) - qv(ii)) + (1.0d0 - theta) * (q_n(ii+1) - q_n(ii)) + q_lat_i
            end if
          end if
          r2 = zv(ii) - eval_modpuls_z(modpuls_rcs(xs_mp_idx(ii)), qv(ii))
          return
        end if
      end if

      sfp1 = q_n(ii)   * abs(q_n(ii))   / max(1.0d0, kp1*kp1)
      sfp2 = q_n(ii+1) * abs(q_n(ii+1)) / max(1.0d0, kp2*kp2)
      sfc1 = qv(ii)    * abs(qv(ii))    / max(1.0d0, kc1*kc1)
      sfc2 = qv(ii+1)  * abs(qv(ii+1))  / max(1.0d0, kc2*kc2)
      if (fric_method == 2) then
        sf_p = 0.5d0 * (sfp1 + sfp2); sf_c = 0.5d0 * (sfc1 + sfc2)
      else if (fric_method == 3) then
        sf_p = sign(sqrt(abs(sfp1 * sfp2)), q_n(ii) + q_n(ii+1))
        sf_c = sign(sqrt(abs(sfc1 * sfc2)), qv(ii)  + qv(ii+1))
      else if (fric_method == 4) then
        if (sfp1 * sfp2 > 0.0d0) then
          sf_p = 2.0d0 * sfp1 * sfp2 / max(1.0d-12, abs(sfp1) + abs(sfp2))
        else
          sf_p = 0.5d0 * (sfp1 + sfp2)
        end if
        if (sfc1 * sfc2 > 0.0d0) then
          sf_c = 2.0d0 * sfc1 * sfc2 / max(1.0d-12, abs(sfc1) + abs(sfc2))
        else
          sf_c = 0.5d0 * (sfc1 + sfc2)
        end if
      else
        qp_sum = q_n(ii) + q_n(ii+1)
        qc_sum = qv(ii)  + qv(ii+1)
        sf_p = qp_sum * abs(qp_sum) / max(1.0d0, (kp1 + kp2) * (kp1 + kp2))
        sf_c = qc_sum * abs(qc_sum) / max(1.0d0, (kc1 + kc2) * (kc1 + kc2))
      end if
      a_avg = 0.5d0 * (ac1 + ac2)

      ! Local partial inertia (LPI). Freeze the reach factor over the
      ! Newton solve, using the higher Froude number at the two ends.
      froude = 0.0d0
      if (reduce_inertia) then
        froude = max(abs(q_n(ii)) * sqrt(tp1 / (g * ap1**3)), abs(q_n(ii+1)) * sqrt(tp2 / (g * ap2**3)))
      end if
      inertia = inertia_factor(reduce_inertia, froude, froude_limit, froude_power)
      r2 = inertia * (0.5d0 * ((qv(ii) + qv(ii+1)) - (q_n(ii) + q_n(ii+1))) * dx_f / dt &
           + momentum_flux(q_n(ii+1), qv(ii+1), ap2, bp2, theta) &
           - momentum_flux(q_n(ii), qv(ii), ap1, bp1, theta)) &
           + g * a_avg * (theta * (zv(ii+1) - zv(ii)) + (1.0d0 - theta) * (z_n(ii+1) - z_n(ii))) &
           + g * a_avg * dx_f * (theta * sf_c + (1.0d0 - theta) * sf_p)
    end subroutine eval_cell_2eq

    subroutine eval_reach_ends(rr, zv, qv, zsav, r_us, r_ds)
      integer, intent(in) :: rr
      real(real64), intent(in) :: zv(nxs), qv(nxs), zsav(max(1,nsa))
      real(real64), intent(out) :: r_us, r_ds
      real(real64) :: ac1, kc1, tc1, acc1, bc1, bc_val
      integer :: c_xs, jid

      c_xs = icsu(rr)
      jid = end_us(rr)%junc_id
      if (jid == 0) then
        if (xs_bc_kind(c_xs) == BC_STAGE) then
          r_us = zv(c_xs) - eval_ts(bcs(xs_bc_idx(c_xs)), t_curr)
        else
          bc_val = 100.0d0
          if (xs_bc_idx(c_xs) > 0) bc_val = eval_ts(bcs(xs_bc_idx(c_xs)), t_curr)
          r_us = qv(c_xs) - bc_val
        end if
      else if (jid < 0 .and. -jid <= nsa) then
        r_us = zv(c_xs) - zsav(-jid)
      else if (end_us(rr)%is_junc_anchor) then
        r_us = junction_q_sum(jid, qv)
      else
        r_us = zv(c_xs) - zv(junc_anchor_xs(jid))
      end if

      c_xs = icsd(rr)
      jid = end_ds(rr)%junc_id
      if (jid == 0) then
        if (xs_bc_kind(c_xs) == BC_STAGE) then
          r_ds = zv(c_xs) - eval_ts(bcs(xs_bc_idx(c_xs)), t_curr)
        else if (xs_bc_kind(c_xs) == BC_RATING) then
          r_ds = qv(c_xs) - eval_rating_curve(bcs(xs_bc_idx(c_xs)), zv(c_xs))
        else
          call interp_htab(xs(c_xs), xval, zv(c_xs), ac1, kc1, tc1, acc1, bc1)
          bc_val = 0.0005d0
          if (xs_bc_idx(c_xs) > 0) bc_val = max(1.0d-6, bcs(xs_bc_idx(c_xs))%slope)
          r_ds = qv(c_xs) - kc1 * sqrt(bc_val)
        end if
      else if (jid < 0 .and. -jid <= nsa) then
        r_ds = zv(c_xs) - zsav(-jid)
      else if (end_ds(rr)%is_junc_anchor) then
        r_ds = junction_q_sum(jid, qv)
      else
        r_ds = zv(c_xs) - zv(junc_anchor_xs(jid))
      end if
    end subroutine eval_reach_ends

    subroutine eval_sa_eq(ii, zv, qv, zsav, rsa)
      integer, intent(in) :: ii
      real(real64), intent(in) :: zv(nxs), qv(nxs), zsav(max(1,nsa))
      real(real64), intent(out) :: rsa
      real(real64) :: v1, v0, area_s, area_s0, q_net, q_w, z_gw, z_eff_gw
      integer :: k2, cc_l

      call sa_vol_area(sa(ii), ve_vals, zsav(ii),     v1, area_s)
      call sa_vol_area(sa(ii), ve_vals, sa(ii)%z_curr, v0, area_s0)
      q_net = 0.0d0
      do k2 = 1, nreach
        if (end_ds(k2)%junc_id == -ii) q_net = q_net + qv(icsd(k2))
        if (end_us(k2)%junc_id == -ii) q_net = q_net - qv(icsu(k2))
      end do
      do k2 = 1, nst
        if (strs(k2)%kind == 2 .and. strs(k2)%sa_idx == ii .and. strs(k2)%xs_us >= 1) then
          do cc_l = strs(k2)%xs_us, min(nxs - 1, max(strs(k2)%xs_us, strs(k2)%xs_end))
            q_net = q_net + warmup_ramp * lateral_struct_cell_q(cc_l, strs(k2), k2, xs, zv, &
                    zsav(ii), prof_sta, prof_elev, cgs, ncg, g, phi_u, ggs(:ngg))
          end do
        else if (strs(k2)%kind == 3) then
          if (strs(k2)%sa_us == ii .or. strs(k2)%sa_ds == ii) then
            q_w = warmup_ramp * (weir_flow_profile_sub(zsav(strs(k2)%sa_us), zsav(strs(k2)%sa_us), zsav(strs(k2)%sa_ds), &
                  strs(k2), prof_sta, prof_elev) + &
                  culv_grps_flow_sub(zsav(strs(k2)%sa_us), zsav(strs(k2)%sa_ds), k2, strs(k2), cgs, ncg, g, phi_u))
            if (strs(k2)%sa_us == ii) q_net = q_net - q_w
            if (strs(k2)%sa_ds == ii) q_net = q_net + q_w
          end if
        end if
      end do
      do k2 = 1, ngw
        if (gws(k2)%xs_us == 0 .and. gws(k2)%sa_idx == ii) then
          z_gw = eval_gw_ts(gws(k2), t_curr)
          if (zsav(ii) > sa(ii)%min_elev + 1.0d-4 .or. z_gw > sa(ii)%min_elev) then
            z_eff_gw = max(z_gw, sa(ii)%min_elev - max(1.0d0, dble(gws(k2)%kind)))
            q_net = q_net + (gws(k2)%coeff / 3600.0d0) * area_s * &
                    (z_eff_gw - zsav(ii)) / max(1.0d0, dble(gws(k2)%kind))
          end if
        end if
      end do
      rsa = (v1 - v0) / dt - q_net
    end subroutine eval_sa_eq

    subroutine eval_res(zv, qv, zsav, res)
      real(real64), intent(in) :: zv(nxs), qv(nxs), zsav(max(1,nsa))
      real(real64), intent(out) :: res(nunk)
      real(real64) :: r1, r2, r_us, r_ds, rsa
      integer :: ii, rr

      res = 0.0d0
      do rr = 1, nreach
        do ii = icsu(rr), icsd(rr) - 1
          call eval_cell_2eq(ii, zv, qv, zsav, r1, r2)
          res(2*ii - 1) = r1
          res(2*ii)     = r2
        end do
        call eval_reach_ends(rr, zv, qv, zsav, r_us, r_ds)
        res(2*icsd(rr) - 1) = r_us
        res(2*icsd(rr))     = r_ds
      end do
      do ii = 1, nxs
        if (.not. xs_covered(ii)) then
          res(2*ii - 1) = zv(ii) - xs(ii)%z_init
          res(2*ii)     = qv(ii)
        end if
      end do
      do ii = 1, nsa
        call eval_sa_eq(ii, zv, qv, zsav, rsa)
        res(2*nxs + ii) = rsa
      end do
    end subroutine eval_res

  end subroutine assemble_preissmann_exact

end module unet1d_solver
