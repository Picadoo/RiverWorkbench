module geom_preprocess_htab_subgrid_engine
    use, intrinsic :: iso_fortran_env, only: real64, int32
    use, intrinsic :: iso_c_binding, only: c_float, c_double, c_int32_t
    use, intrinsic :: ieee_arithmetic, only: ieee_is_finite, ieee_is_nan
    implicit none
    private

    integer, parameter, public :: GP_UNIT_US = 1
    integer, parameter, public :: GP_UNIT_SI = 2

    real(real64), parameter, public :: GP_KN_US = 1.48592_real64
    real(real64), parameter, public :: GP_KN_SI = 1.0_real64
    real(real64), parameter, public :: GP_GRAV_US = 32.174_real64
    real(real64), parameter, public :: GP_GRAV_SI = 9.80665_real64

    integer, parameter :: MAX_PANEL_BRK = 512

    type, public :: gp_ineff_box_t
        real(real64) :: sta_l = 0.0_real64
        real(real64) :: sta_r = 0.0_real64
        real(real64) :: trig_el = 0.0_real64
        logical :: is_perm = .false.
    end type gp_ineff_box_t

    type, public :: gp_obstruct_t
        real(real64) :: sta_l = 0.0_real64
        real(real64) :: sta_r = 0.0_real64
        real(real64) :: top_el = 0.0_real64
    end type gp_obstruct_t

    type, public :: gp_htab_bracket_t
        real(real64) :: z_start = 0.0_real64
        real(real64) :: dz = 1.0_real64
        integer :: n_steps = 20
    end type gp_htab_bracket_t

    type, public :: gp_xs_t
        character(len=32) :: rs_label = ''
        integer :: unit_sys = GP_UNIT_US
        integer :: npts = 0
        real(real64), allocatable :: sta(:)
        real(real64), allocatable :: elev(:)
        real(real64) :: lb_sta = 0.0_real64
        real(real64) :: rb_sta = 0.0_real64
        real(real64) :: n_lob = 0.035_real64
        real(real64) :: n_ch = 0.035_real64
        real(real64) :: n_rob = 0.035_real64
        integer :: n_mann = 0
        real(real64), allocatable :: mann_sta(:)
        real(real64), allocatable :: mann_n(:)
        logical :: levee_l_on = .false.
        real(real64) :: levee_l_sta = 0.0_real64
        real(real64) :: levee_l_el = 0.0_real64
        logical :: levee_r_on = .false.
        real(real64) :: levee_r_sta = 0.0_real64
        real(real64) :: levee_r_el = 0.0_real64
        integer :: n_ineff = 0
        type(gp_ineff_box_t), allocatable :: ineff(:)
        integer :: n_obstruct = 0
        type(gp_obstruct_t), allocatable :: obstruct(:)
        real(real64) :: htab_z0 = 0.0_real64
        real(real64) :: htab_dz = 0.0_real64
        integer :: htab_n = 0
        integer :: n_horiz_lob = 1
        integer :: n_horiz_ch = 1
        integer :: n_horiz_rob = 1
    end type gp_xs_t

    type, public :: gp_htab_row_t
        real(real64) :: z = 0.0_real64
        real(real64) :: area_tot = 0.0_real64
        real(real64) :: area_lob = 0.0_real64
        real(real64) :: area_ch = 0.0_real64
        real(real64) :: area_rob = 0.0_real64
        real(real64) :: area_storage = 0.0_real64
        real(real64) :: k_tot = 0.0_real64
        real(real64) :: k_lob = 0.0_real64
        real(real64) :: k_ch = 0.0_real64
        real(real64) :: k_rob = 0.0_real64
        real(real64) :: wp_tot = 0.0_real64
        real(real64) :: wp_lob = 0.0_real64
        real(real64) :: wp_ch = 0.0_real64
        real(real64) :: wp_rob = 0.0_real64
        real(real64) :: r_hyd = 0.0_real64
        real(real64) :: r_lob = 0.0_real64
        real(real64) :: r_ch = 0.0_real64
        real(real64) :: r_rob = 0.0_real64
        real(real64) :: topw_tot = 0.0_real64
        real(real64) :: topw_lob = 0.0_real64
        real(real64) :: topw_ch = 0.0_real64
        real(real64) :: topw_rob = 0.0_real64
        real(real64) :: alpha = 1.0_real64
        real(real64) :: beta = 1.0_real64
    end type gp_htab_row_t

    type, public :: gp_htab_table_t
        integer :: nrows = 0
        real(real64) :: z_invert = 0.0_real64
        real(real64) :: z_top = 0.0_real64
        type(gp_htab_row_t), allocatable :: rows(:)
    end type gp_htab_table_t

    type, public :: gp_subgrid_tri_t
        real(real64) :: z1 = 0.0_real64
        real(real64) :: z2 = 0.0_real64
        real(real64) :: z3 = 0.0_real64
        real(real64) :: area = 0.0_real64
    end type gp_subgrid_tri_t

    type, public :: gp_subgrid_cell_t
        integer :: n_tri = 0
        type(gp_subgrid_tri_t), allocatable :: tris(:)
        real(real64) :: area_total = 0.0_real64
        real(real64) :: z_min = 0.0_real64
        real(real64) :: z_max = 0.0_real64
        real(real64) :: z_mean = 0.0_real64
        integer :: nz_tab = 0
        real(real64), allocatable :: z_tab(:)
        real(real64), allocatable :: vol_tab(:)
        real(real64), allocatable :: aw_tab(:)
    end type gp_subgrid_cell_t

    type, public :: gp_subgrid_face_t
        integer :: cell_l = 0
        integer :: cell_r = 0
        real(real64) :: dx_dist = 1.0_real64
        integer :: unit_sys = GP_UNIT_SI
        integer :: n_pts = 0
        real(real64), allocatable :: s(:)
        real(real64), allocatable :: z(:)
        real(real64), allocatable :: seg_n(:)
        real(real64) :: length_total = 0.0_real64
        real(real64) :: z_min = 0.0_real64
        real(real64) :: z_max = 0.0_real64
        integer :: nz_tab = 0
        real(real64), allocatable :: z_tab(:)
        real(real64), allocatable :: af_tab(:)
        real(real64), allocatable :: pf_tab(:)
        real(real64), allocatable :: wf_tab(:)
        real(real64), allocatable :: kf_tab(:)
    end type gp_subgrid_face_t

    public :: init_gp_xs, free_gp_xs, free_gp_htab_table
    public :: eval_xs_htab_row, build_xs_htab_uniform, build_xs_htab_brackets
    public :: free_subgrid_cell, free_subgrid_face
    public :: init_subgrid_cell_tris, build_subgrid_cell_from_dem_grid
    public :: eval_subgrid_cell_exact, preprocess_subgrid_cell, eval_subgrid_cell_table
    public :: init_subgrid_face, eval_subgrid_face_exact, preprocess_subgrid_face, eval_subgrid_face_table
    public :: step_subgrid_hydrostatic_2d

contains

    pure real(real64) function get_kn(unit_sys) result(kn)
        integer, intent(in) :: unit_sys
        if (unit_sys == GP_UNIT_SI) then
            kn = GP_KN_SI
        else
            kn = GP_KN_US
        end if
    end function get_kn

    subroutine init_gp_xs(xs, rs_label, unit_sys, npts, sta, elev, lb_sta, rb_sta, &
            n_lob, n_ch, n_rob, n_mann, mann_sta, mann_n, levee_l_on, levee_l_sta, levee_l_el, &
            levee_r_on, levee_r_sta, levee_r_el, n_ineff, ineff, n_obstruct, obstruct, &
            n_horiz_lob, n_horiz_ch, n_horiz_rob)
        type(gp_xs_t), intent(out) :: xs
        character(len=*), intent(in) :: rs_label
        integer, intent(in) :: unit_sys, npts
        real(real64), intent(in) :: sta(npts), elev(npts), lb_sta, rb_sta
        real(real64), intent(in) :: n_lob, n_ch, n_rob
        integer, intent(in), optional :: n_mann, n_ineff, n_obstruct
        integer, intent(in), optional :: n_horiz_lob, n_horiz_ch, n_horiz_rob
        real(real64), intent(in), optional :: mann_sta(:), mann_n(:)
        logical, intent(in), optional :: levee_l_on, levee_r_on
        real(real64), intent(in), optional :: levee_l_sta, levee_l_el, levee_r_sta, levee_r_el
        type(gp_ineff_box_t), intent(in), optional :: ineff(:)
        type(gp_obstruct_t), intent(in), optional :: obstruct(:)

        integer :: nm, ni, no

        call free_gp_xs(xs)
        xs%rs_label = rs_label
        xs%unit_sys = unit_sys
        xs%npts = npts
        if (npts > 0) then
            allocate(xs%sta(npts), xs%elev(npts))
            xs%sta(1:npts) = sta(1:npts)
            xs%elev(1:npts) = elev(1:npts)
        end if
        xs%lb_sta = lb_sta
        xs%rb_sta = rb_sta
        xs%n_lob = max(1.0e-6_real64, n_lob)
        xs%n_ch = max(1.0e-6_real64, n_ch)
        xs%n_rob = max(1.0e-6_real64, n_rob)

        nm = 0
        if (present(n_mann)) nm = n_mann
        if (nm > 0 .and. present(mann_sta) .and. present(mann_n)) then
            xs%n_mann = nm
            allocate(xs%mann_sta(nm), xs%mann_n(nm))
            xs%mann_sta(1:nm) = mann_sta(1:nm)
            xs%mann_n(1:nm) = max(1.0e-6_real64, mann_n(1:nm))
        end if

        if (present(levee_l_on)) xs%levee_l_on = levee_l_on
        if (present(levee_l_sta)) xs%levee_l_sta = levee_l_sta
        if (present(levee_l_el)) xs%levee_l_el = levee_l_el
        if (present(levee_r_on)) xs%levee_r_on = levee_r_on
        if (present(levee_r_sta)) xs%levee_r_sta = levee_r_sta
        if (present(levee_r_el)) xs%levee_r_el = levee_r_el

        ni = 0
        if (present(n_ineff)) ni = n_ineff
        if (ni > 0 .and. present(ineff)) then
            xs%n_ineff = ni
            allocate(xs%ineff(ni))
            xs%ineff(1:ni) = ineff(1:ni)
        end if

        no = 0
        if (present(n_obstruct)) no = n_obstruct
        if (no > 0 .and. present(obstruct)) then
            xs%n_obstruct = no
            allocate(xs%obstruct(no))
            xs%obstruct(1:no) = obstruct(1:no)
        end if

        xs%n_horiz_lob = 1
        xs%n_horiz_ch = 1
        xs%n_horiz_rob = 1
        if (present(n_horiz_lob)) xs%n_horiz_lob = max(1, n_horiz_lob)
        if (present(n_horiz_ch)) xs%n_horiz_ch = max(1, n_horiz_ch)
        if (present(n_horiz_rob)) xs%n_horiz_rob = max(1, n_horiz_rob)
    end subroutine init_gp_xs

    subroutine free_gp_xs(xs)
        type(gp_xs_t), intent(inout) :: xs
        if (allocated(xs%sta)) deallocate(xs%sta)
        if (allocated(xs%elev)) deallocate(xs%elev)
        if (allocated(xs%mann_sta)) deallocate(xs%mann_sta)
        if (allocated(xs%mann_n)) deallocate(xs%mann_n)
        if (allocated(xs%ineff)) deallocate(xs%ineff)
        if (allocated(xs%obstruct)) deallocate(xs%obstruct)
        xs%npts = 0
        xs%n_mann = 0
        xs%n_ineff = 0
        xs%n_obstruct = 0
        xs%levee_l_on = .false.
        xs%levee_r_on = .false.
    end subroutine free_gp_xs

    subroutine free_gp_htab_table(htab)
        type(gp_htab_table_t), intent(inout) :: htab
        if (allocated(htab%rows)) deallocate(htab%rows)
        htab%nrows = 0
    end subroutine free_gp_htab_table

    pure integer function zone_for_x(xmid, lb_sta, rb_sta) result(zidx)
        real(real64), intent(in) :: xmid, lb_sta, rb_sta
        if (xmid < lb_sta) then
            zidx = 1
        else if (xmid > rb_sta) then
            zidx = 3
        else
            zidx = 2
        end if
    end function zone_for_x

    pure real(real64) function mann_for_x(xs, xmid, zidx) result(nval)
        type(gp_xs_t), intent(in) :: xs
        real(real64), intent(in) :: xmid
        integer, intent(in) :: zidx
        integer :: m

        if (xs%n_mann > 0) then
            nval = xs%mann_n(1)
            do m = 1, xs%n_mann
                if (xmid >= xs%mann_sta(m)) then
                    nval = xs%mann_n(m)
                else
                    exit
                end if
            end do
        else
            if (zidx == 1) then
                nval = xs%n_lob
            else if (zidx == 3) then
                nval = xs%n_rob
            else
                nval = xs%n_ch
            end if
        end if
        nval = max(1.0e-6_real64, nval)
    end function mann_for_x

    subroutine sort_unique_vals(n, vals, tol)
        integer, intent(inout) :: n
        real(real64), intent(inout) :: vals(:)
        real(real64), intent(in) :: tol
        integer :: i, j, k
        real(real64) :: tmp

        if (n <= 1) return
        do i = 2, n
            tmp = vals(i)
            j = i - 1
            do while (j >= 1 .and. vals(j) > tmp)
                vals(j + 1) = vals(j)
                j = j - 1
            end do
            vals(j + 1) = tmp
        end do
        k = 1
        do i = 2, n
            if (abs(vals(i) - vals(k)) > tol) then
                k = k + 1
                vals(k) = vals(i)
            end if
        end do
        n = k
    end subroutine sort_unique_vals

    pure subroutine accum_linear_subseg(x1, y1, x2, y2, wse, w_seg, a_seg, p_seg)
        real(real64), intent(in) :: x1, y1, x2, y2, wse
        real(real64), intent(out) :: w_seg, a_seg, p_seg
        real(real64) :: d1, d2, dx, dy, t, xi, yi

        w_seg = 0.0_real64
        a_seg = 0.0_real64
        p_seg = 0.0_real64

        d1 = wse - y1
        d2 = wse - y2
        if (d1 <= 0.0_real64 .and. d2 <= 0.0_real64) return

        if (d1 > 0.0_real64 .and. d2 > 0.0_real64) then
            dx = abs(x2 - x1)
            dy = y2 - y1
            w_seg = dx
            a_seg = 0.5_real64 * (d1 + d2) * dx
            p_seg = sqrt(dx * dx + dy * dy)
        else if (d1 > 0.0_real64 .and. d2 <= 0.0_real64) then
            t = d1 / (d1 - d2)
            xi = x1 + t * (x2 - x1)
            yi = wse
            dx = abs(xi - x1)
            dy = yi - y1
            w_seg = dx
            a_seg = 0.5_real64 * d1 * dx
            p_seg = sqrt(dx * dx + dy * dy)
        else
            t = (-d1) / (d2 - d1)
            xi = x1 + t * (x2 - x1)
            yi = wse
            dx = abs(x2 - xi)
            dy = y2 - yi
            w_seg = dx
            a_seg = 0.5_real64 * d2 * dx
            p_seg = sqrt(dx * dx + dy * dy)
        end if
    end subroutine accum_linear_subseg

    pure real(real64) function interp_bed_at_x(xs, xq) result(yq)
        type(gp_xs_t), intent(in) :: xs
        real(real64), intent(in) :: xq
        integer :: i
        real(real64) :: t

        yq = xs%elev(1)
        if (xq <= xs%sta(1)) then
            yq = xs%elev(1)
            return
        end if
        if (xq >= xs%sta(xs%npts)) then
            yq = xs%elev(xs%npts)
            return
        end if
        do i = 1, xs%npts - 1
            if (xq >= xs%sta(i) .and. xq <= xs%sta(i + 1)) then
                if (abs(xs%sta(i + 1) - xs%sta(i)) <= 1.0e-12_real64) then
                    yq = min(xs%elev(i), xs%elev(i + 1))
                else
                    t = (xq - xs%sta(i)) / (xs%sta(i + 1) - xs%sta(i))
                    yq = xs%elev(i) + t * (xs%elev(i + 1) - xs%elev(i))
                end if
                return
            end if
        end do
    end function interp_bed_at_x

    subroutine accum_piece_with_ineff(xa, ya, xb, yb, wse, perm_floor, temp_blocked, &
            a_stor, w_act, a_act, p_act)
        real(real64), intent(in) :: xa, ya, xb, yb, wse, perm_floor
        logical, intent(in) :: temp_blocked
        real(real64), intent(out) :: a_stor, w_act, a_act, p_act
        real(real64) :: w_raw, a_raw, p_raw, t, xc, dx1, dx2
        real(real64) :: w1, a1, p1, w2, a2, p2

        call accum_linear_subseg(xa, ya, xb, yb, wse, w_raw, a_raw, p_raw)
        a_stor = a_raw
        w_act = 0.0_real64
        a_act = 0.0_real64
        p_act = 0.0_real64

        if (temp_blocked) return

        if (perm_floor > -1.0e20_real64) then
            if (wse <= perm_floor) return
            if (ya <= perm_floor .and. yb <= perm_floor) then
                dx1 = abs(xb - xa)
                w_act = dx1
                a_act = (wse - perm_floor) * dx1
                p_act = 0.0_real64
            else if (ya >= perm_floor .and. yb >= perm_floor) then
                w_act = w_raw
                a_act = a_raw
                p_act = p_raw
            else if (ya < perm_floor .and. yb > perm_floor) then
                t = (perm_floor - ya) / (yb - ya)
                xc = xa + t * (xb - xa)
                dx1 = abs(xc - xa)
                w1 = dx1
                a1 = (wse - perm_floor) * dx1
                p1 = 0.0_real64
                call accum_linear_subseg(xc, perm_floor, xb, yb, wse, w2, a2, p2)
                w_act = w1 + w2
                a_act = a1 + a2
                p_act = p1 + p2
            else
                t = (ya - perm_floor) / (ya - yb)
                xc = xa + t * (xb - xa)
                call accum_linear_subseg(xa, ya, xc, perm_floor, wse, w1, a1, p1)
                dx2 = abs(xb - xc)
                w2 = dx2
                a2 = (wse - perm_floor) * dx2
                p2 = 0.0_real64
                w_act = w1 + w2
                a_act = a1 + a2
                p_act = p1 + p2
            end if
        else
            w_act = w_raw
            a_act = a_raw
            p_act = p_raw
        end if
    end subroutine accum_piece_with_ineff

    subroutine accum_segment_panel(xa, ya, xb, yb, wse, obst_floor, perm_floor, &
            temp_blocked, a_stor, w_act, a_act, p_act)
        real(real64), intent(in) :: xa, ya, xb, yb, wse, obst_floor, perm_floor
        logical, intent(in) :: temp_blocked
        real(real64), intent(out) :: a_stor, w_act, a_act, p_act
        real(real64) :: t, xc, as1, wa1, aa1, pa1, as2, wa2, aa2, pa2

        a_stor = 0.0_real64
        w_act = 0.0_real64
        a_act = 0.0_real64
        p_act = 0.0_real64

        if (obst_floor <= -1.0e20_real64 .or. (ya >= obst_floor .and. yb >= obst_floor)) then
            call accum_piece_with_ineff(xa, ya, xb, yb, wse, perm_floor, temp_blocked, &
                a_stor, w_act, a_act, p_act)
        else if (ya <= obst_floor .and. yb <= obst_floor) then
            call accum_piece_with_ineff(xa, obst_floor, xb, obst_floor, wse, perm_floor, &
                temp_blocked, a_stor, w_act, a_act, p_act)
        else if (ya < obst_floor .and. yb > obst_floor) then
            t = (obst_floor - ya) / (yb - ya)
            xc = xa + t * (xb - xa)
            call accum_piece_with_ineff(xa, obst_floor, xc, obst_floor, wse, perm_floor, &
                temp_blocked, as1, wa1, aa1, pa1)
            call accum_piece_with_ineff(xc, obst_floor, xb, yb, wse, perm_floor, &
                temp_blocked, as2, wa2, aa2, pa2)
            a_stor = as1 + as2
            w_act = wa1 + wa2
            a_act = aa1 + aa2
            p_act = pa1 + pa2
        else
            t = (ya - obst_floor) / (ya - yb)
            xc = xa + t * (xb - xa)
            call accum_piece_with_ineff(xa, ya, xc, obst_floor, wse, perm_floor, &
                temp_blocked, as1, wa1, aa1, pa1)
            call accum_piece_with_ineff(xc, obst_floor, xb, obst_floor, wse, perm_floor, &
                temp_blocked, as2, wa2, aa2, pa2)
            a_stor = as1 + as2
            w_act = wa1 + wa2
            a_act = aa1 + aa2
            p_act = pa1 + pa2
        end if
    end subroutine accum_segment_panel

    subroutine panel_props_at_x(xs, xmid, wse, zidx, nval, levee_blk, temp_blk, perm_flr, obst_flr)
        type(gp_xs_t), intent(in) :: xs
        real(real64), intent(in) :: xmid, wse
        integer, intent(out) :: zidx
        real(real64), intent(out) :: nval, perm_flr, obst_flr
        logical, intent(out) :: levee_blk, temp_blk
        integer :: m

        zidx = zone_for_x(xmid, xs%lb_sta, xs%rb_sta)
        nval = mann_for_x(xs, xmid, zidx)
        levee_blk = .false.
        if (xs%levee_l_on .and. wse <= xs%levee_l_el .and. xmid < xs%levee_l_sta) levee_blk = .true.
        if (xs%levee_r_on .and. wse <= xs%levee_r_el .and. xmid > xs%levee_r_sta) levee_blk = .true.

        temp_blk = .false.
        perm_flr = -1.0e30_real64
        do m = 1, xs%n_ineff
            if (xmid >= xs%ineff(m)%sta_l .and. xmid <= xs%ineff(m)%sta_r) then
                if (xs%ineff(m)%is_perm) then
                    perm_flr = max(perm_flr, xs%ineff(m)%trig_el)
                else if (wse <= xs%ineff(m)%trig_el) then
                    temp_blk = .true.
                end if
            end if
        end do

        obst_flr = -1.0e30_real64
        do m = 1, xs%n_obstruct
            if (xmid >= xs%obstruct(m)%sta_l .and. xmid <= xs%obstruct(m)%sta_r) then
                obst_flr = max(obst_flr, xs%obstruct(m)%top_el)
            end if
        end do
    end subroutine panel_props_at_x

    subroutine add_break_if_inside(brk, nb, xval, xmin, xmax)
        real(real64), intent(inout) :: brk(:)
        integer, intent(inout) :: nb
        real(real64), intent(in) :: xval, xmin, xmax
        if (xval > xmin .and. xval < xmax .and. nb < size(brk)) then
            nb = nb + 1
            brk(nb) = xval
        end if
    end subroutine add_break_if_inside

    !> Evaluate 1D cross-section HTAB properties at a single stage wse.
    subroutine eval_xs_htab_row(xs, wse, row)
        type(gp_xs_t), intent(in) :: xs
        real(real64), intent(in) :: wse
        type(gp_htab_row_t), intent(out) :: row

        real(real64) :: brk(MAX_PANEL_BRK)
        integer :: nb, npanels, m, i, p, zidx
        real(real64) :: xmin, xmax, kn
        real(real64), allocatable :: pan_a(:), pan_p(:), pan_w(:), pan_n(:)
        real(real64), allocatable :: pan_perm(:), pan_obst(:)
        integer, allocatable :: pan_z(:)
        logical, allocatable :: pan_lev(:), pan_tineff(:)
        real(real64) :: x1, y1, x2, y2, xa, xb, ta, tb, ya, yb
        real(real64) :: xmid, a_st, w_ac, a_ac, p_ac, w_s, a_s, p_s
        real(real64) :: a_z(3), p_z(3), w_z(3), k_z(3), r_pan, k_pan
        real(real64) :: sum_k3_a2, sum_k2_a, y_edge, wp_wall

        row = gp_htab_row_t()
        row%z = wse
        if (xs%npts < 2) return

        kn = get_kn(xs%unit_sys)
        xmin = xs%sta(1)
        xmax = xs%sta(xs%npts)

        nb = 2
        brk(1) = xmin
        brk(2) = xmax
        call add_break_if_inside(brk, nb, xs%lb_sta, xmin, xmax)
        call add_break_if_inside(brk, nb, xs%rb_sta, xmin, xmax)
        do m = 1, xs%n_mann
            call add_break_if_inside(brk, nb, xs%mann_sta(m), xmin, xmax)
        end do
        if (xs%levee_l_on) call add_break_if_inside(brk, nb, xs%levee_l_sta, xmin, xmax)
        if (xs%levee_r_on) call add_break_if_inside(brk, nb, xs%levee_r_sta, xmin, xmax)
        do m = 1, xs%n_ineff
            call add_break_if_inside(brk, nb, xs%ineff(m)%sta_l, xmin, xmax)
            call add_break_if_inside(brk, nb, xs%ineff(m)%sta_r, xmin, xmax)
        end do
        do m = 1, xs%n_obstruct
            call add_break_if_inside(brk, nb, xs%obstruct(m)%sta_l, xmin, xmax)
            call add_break_if_inside(brk, nb, xs%obstruct(m)%sta_r, xmin, xmax)
        end do
        if (xs%n_horiz_lob > 1 .and. xs%lb_sta > xmin) then
            do m = 1, xs%n_horiz_lob - 1
                xmid = xmin + (xs%lb_sta - xmin) * real(m, real64) / real(xs%n_horiz_lob, real64)
                call add_break_if_inside(brk, nb, xmid, xmin, xmax)
            end do
        end if
        if (xs%n_horiz_ch > 1 .and. xs%rb_sta > xs%lb_sta) then
            do m = 1, xs%n_horiz_ch - 1
                xmid = xs%lb_sta + (xs%rb_sta - xs%lb_sta) * real(m, real64) / real(xs%n_horiz_ch, real64)
                call add_break_if_inside(brk, nb, xmid, xmin, xmax)
            end do
        end if
        if (xs%n_horiz_rob > 1 .and. xmax > xs%rb_sta) then
            do m = 1, xs%n_horiz_rob - 1
                xmid = xs%rb_sta + (xmax - xs%rb_sta) * real(m, real64) / real(xs%n_horiz_rob, real64)
                call add_break_if_inside(brk, nb, xmid, xmin, xmax)
            end do
        end if
        call sort_unique_vals(nb, brk, 1.0e-9_real64)

        npanels = max(1, nb - 1)
        allocate(pan_a(npanels), pan_p(npanels), pan_w(npanels), pan_n(npanels))
        allocate(pan_perm(npanels), pan_obst(npanels), pan_z(npanels))
        allocate(pan_lev(npanels), pan_tineff(npanels))
        pan_a = 0.0_real64
        pan_p = 0.0_real64
        pan_w = 0.0_real64

        do p = 1, npanels
            xmid = 0.5_real64 * (brk(p) + brk(p + 1))
            call panel_props_at_x(xs, xmid, wse, pan_z(p), pan_n(p), &
                pan_lev(p), pan_tineff(p), pan_perm(p), pan_obst(p))
        end do

        do i = 1, xs%npts - 1
            x1 = xs%sta(i); y1 = xs%elev(i)
            x2 = xs%sta(i + 1); y2 = xs%elev(i + 1)
            if (x2 <= x1 + 1.0e-12_real64) then
                if (wse > min(y1, y2)) then
                    p = 1
                    do m = 1, npanels
                        if (x1 >= brk(m) .and. x1 <= brk(m + 1)) then
                            p = m
                            exit
                        end if
                    end do
                    if (.not. pan_lev(p) .and. .not. pan_tineff(p)) then
                        call accum_linear_subseg(x1, max(y1, pan_obst(p), pan_perm(p)), &
                            x2, max(y2, pan_obst(p), pan_perm(p)), wse, w_s, a_s, p_s)
                        pan_p(p) = pan_p(p) + p_s
                    end if
                end if
                cycle
            end if

            do p = 1, npanels
                if (brk(p + 1) <= x1 .or. brk(p) >= x2) cycle
                xa = max(x1, brk(p))
                xb = min(x2, brk(p + 1))
                if (xb <= xa + 1.0e-12_real64) cycle
                if (pan_lev(p)) cycle

                ta = (xa - x1) / (x2 - x1)
                tb = (xb - x1) / (x2 - x1)
                ya = y1 + ta * (y2 - y1)
                yb = y1 + tb * (y2 - y1)

                call accum_segment_panel(xa, ya, xb, yb, wse, pan_obst(p), pan_perm(p), &
                    pan_tineff(p), a_st, w_ac, a_ac, p_ac)
                row%area_storage = row%area_storage + a_st
                pan_a(p) = pan_a(p) + a_ac
                pan_w(p) = pan_w(p) + w_ac
                pan_p(p) = pan_p(p) + p_ac
            end do
        end do

        ! Vertical levee wall wetted perimeter if water touches active side of levee
        if (xs%levee_l_on .and. wse <= xs%levee_l_el) then
            if (xs%levee_l_sta > xmin .and. xs%levee_l_sta < xmax) then
                y_edge = interp_bed_at_x(xs, xs%levee_l_sta)
                wp_wall = max(0.0_real64, wse - y_edge)
                if (wp_wall > 0.0_real64) then
                    do p = 1, npanels
                        if (abs(brk(p) - xs%levee_l_sta) <= 1.0e-9_real64 .and. &
                                .not. pan_lev(p) .and. .not. pan_tineff(p)) then
                            pan_p(p) = pan_p(p) + wp_wall
                            exit
                        end if
                    end do
                end if
            end if
        end if
        if (xs%levee_r_on .and. wse <= xs%levee_r_el) then
            if (xs%levee_r_sta > xmin .and. xs%levee_r_sta < xmax) then
                y_edge = interp_bed_at_x(xs, xs%levee_r_sta)
                wp_wall = max(0.0_real64, wse - y_edge)
                if (wp_wall > 0.0_real64) then
                    do p = 1, npanels
                        if (abs(brk(p + 1) - xs%levee_r_sta) <= 1.0e-9_real64 .and. &
                                .not. pan_lev(p) .and. .not. pan_tineff(p)) then
                            pan_p(p) = pan_p(p) + wp_wall
                            exit
                        end if
                    end do
                end if
            end if
        end if

        ! Vertical obstruction side-wall wetted perimeter on adjacent active panels
        do m = 1, xs%n_obstruct
            if (xs%obstruct(m)%sta_l > xmin .and. xs%obstruct(m)%sta_l < xmax) then
                y_edge = interp_bed_at_x(xs, xs%obstruct(m)%sta_l)
                wp_wall = max(0.0_real64, min(wse, xs%obstruct(m)%top_el) - y_edge)
                if (wp_wall > 0.0_real64) then
                    do p = 1, npanels
                        if (abs(brk(p + 1) - xs%obstruct(m)%sta_l) <= 1.0e-9_real64 .and. &
                                pan_obst(p) < xs%obstruct(m)%top_el - 1.0e-9_real64 .and. &
                                .not. pan_lev(p) .and. .not. pan_tineff(p)) then
                            pan_p(p) = pan_p(p) + wp_wall
                            exit
                        end if
                    end do
                end if
            end if
            if (xs%obstruct(m)%sta_r > xmin .and. xs%obstruct(m)%sta_r < xmax) then
                y_edge = interp_bed_at_x(xs, xs%obstruct(m)%sta_r)
                wp_wall = max(0.0_real64, min(wse, xs%obstruct(m)%top_el) - y_edge)
                if (wp_wall > 0.0_real64) then
                    do p = 1, npanels
                        if (abs(brk(p) - xs%obstruct(m)%sta_r) <= 1.0e-9_real64 .and. &
                                pan_obst(p) < xs%obstruct(m)%top_el - 1.0e-9_real64 .and. &
                                .not. pan_lev(p) .and. .not. pan_tineff(p)) then
                            pan_p(p) = pan_p(p) + wp_wall
                            exit
                        end if
                    end do
                end if
            end if
        end do

        a_z = 0.0_real64
        p_z = 0.0_real64
        w_z = 0.0_real64
        k_z = 0.0_real64

        do p = 1, npanels
            zidx = pan_z(p)
            a_z(zidx) = a_z(zidx) + pan_a(p)
            p_z(zidx) = p_z(zidx) + pan_p(p)
            w_z(zidx) = w_z(zidx) + pan_w(p)
            if (pan_a(p) > 1.0e-14_real64 .and. pan_p(p) > 1.0e-14_real64) then
                r_pan = pan_a(p) / pan_p(p)
                k_pan = (kn / pan_n(p)) * pan_a(p) * (r_pan**(2.0_real64 / 3.0_real64))
                k_z(zidx) = k_z(zidx) + k_pan
            end if
        end do

        row%area_lob = a_z(1); row%area_ch = a_z(2); row%area_rob = a_z(3)
        row%wp_lob = p_z(1);   row%wp_ch = p_z(2);   row%wp_rob = p_z(3)
        row%topw_lob = w_z(1); row%topw_ch = w_z(2); row%topw_rob = w_z(3)
        row%k_lob = k_z(1);    row%k_ch = k_z(2);    row%k_rob = k_z(3)

        if (p_z(1) > 1.0e-14_real64) row%r_lob = a_z(1) / p_z(1)
        if (p_z(2) > 1.0e-14_real64) row%r_ch  = a_z(2) / p_z(2)
        if (p_z(3) > 1.0e-14_real64) row%r_rob = a_z(3) / p_z(3)

        row%area_tot = sum(a_z)
        row%wp_tot = sum(p_z)
        row%topw_tot = sum(w_z)
        row%k_tot = sum(k_z)
        if (row%wp_tot > 1.0e-14_real64) row%r_hyd = row%area_tot / row%wp_tot

        if (row%k_tot > 1.0e-14_real64 .and. row%area_tot > 1.0e-14_real64) then
            sum_k3_a2 = 0.0_real64
            sum_k2_a = 0.0_real64
            do zidx = 1, 3
                if (a_z(zidx) > 1.0e-14_real64 .and. k_z(zidx) > 0.0_real64) then
                    sum_k3_a2 = sum_k3_a2 + (k_z(zidx)**3) / (a_z(zidx)**2)
                    sum_k2_a = sum_k2_a + (k_z(zidx)**2) / a_z(zidx)
                end if
            end do
            row%alpha = max(1.0_real64, ((row%area_tot**2) / (row%k_tot**3)) * sum_k3_a2)
            row%beta = max(1.0_real64, (row%area_tot / (row%k_tot**2)) * sum_k2_a)
        else
            row%alpha = 1.0_real64
            row%beta = 1.0_real64
        end if

        deallocate(pan_a, pan_p, pan_w, pan_n, pan_perm, pan_obst, pan_z, pan_lev, pan_tineff)
    end subroutine eval_xs_htab_row

    subroutine build_xs_htab_uniform(xs, z0, dz, n_rows, htab)
        type(gp_xs_t), intent(in) :: xs
        real(real64), intent(in) :: z0, dz
        integer, intent(in) :: n_rows
        type(gp_htab_table_t), intent(out) :: htab
        type(gp_htab_bracket_t) :: brk(1)

        brk(1)%z_start = z0
        brk(1)%dz = dz
        brk(1)%n_steps = max(1, n_rows)
        call build_xs_htab_brackets(xs, 1, brk, htab)
    end subroutine build_xs_htab_uniform

    subroutine build_xs_htab_brackets(xs, n_brk, brackets, htab)
        type(gp_xs_t), intent(in) :: xs
        integer, intent(in) :: n_brk
        type(gp_htab_bracket_t), intent(in) :: brackets(n_brk)
        type(gp_htab_table_t), intent(out) :: htab
        integer :: total, b, k, idx
        real(real64) :: z_cur

        call free_gp_htab_table(htab)
        if (xs%npts < 2 .or. n_brk < 1) return

        total = 0
        do b = 1, n_brk
            total = total + max(0, brackets(b)%n_steps)
        end do
        if (total <= 0) return

        htab%nrows = total
        htab%z_invert = minval(xs%elev(1:xs%npts))
        allocate(htab%rows(total))

        idx = 0
        do b = 1, n_brk
            do k = 1, brackets(b)%n_steps
                idx = idx + 1
                z_cur = brackets(b)%z_start + real(k - 1, real64) * brackets(b)%dz
                call eval_xs_htab_row(xs, z_cur, htab%rows(idx))
            end do
        end do
        htab%z_top = htab%rows(total)%z
    end subroutine build_xs_htab_brackets

    subroutine free_subgrid_cell(cell)
        type(gp_subgrid_cell_t), intent(inout) :: cell
        if (allocated(cell%tris)) deallocate(cell%tris)
        if (allocated(cell%z_tab)) deallocate(cell%z_tab)
        if (allocated(cell%vol_tab)) deallocate(cell%vol_tab)
        if (allocated(cell%aw_tab)) deallocate(cell%aw_tab)
        cell%n_tri = 0
        cell%nz_tab = 0
    end subroutine free_subgrid_cell

    subroutine free_subgrid_face(face)
        type(gp_subgrid_face_t), intent(inout) :: face
        if (allocated(face%s)) deallocate(face%s)
        if (allocated(face%z)) deallocate(face%z)
        if (allocated(face%seg_n)) deallocate(face%seg_n)
        if (allocated(face%z_tab)) deallocate(face%z_tab)
        if (allocated(face%af_tab)) deallocate(face%af_tab)
        if (allocated(face%pf_tab)) deallocate(face%pf_tab)
        if (allocated(face%wf_tab)) deallocate(face%wf_tab)
        if (allocated(face%kf_tab)) deallocate(face%kf_tab)
        face%n_pts = 0
        face%nz_tab = 0
    end subroutine free_subgrid_face

    pure subroutine sort3(a, b, c)
        real(real64), intent(inout) :: a, b, c
        real(real64) :: t
        if (a > b) then; t = a; a = b; b = t; end if
        if (b > c) then; t = b; b = c; c = t; end if
        if (a > b) then; t = a; a = b; b = t; end if
    end subroutine sort3

    subroutine init_subgrid_cell_tris(cell, n_tri, z1, z2, z3, tri_area)
        type(gp_subgrid_cell_t), intent(out) :: cell
        integer, intent(in) :: n_tri
        real(real64), intent(in) :: z1(n_tri), z2(n_tri), z3(n_tri), tri_area(n_tri)
        integer :: i
        real(real64) :: a, b, c, sum_zm

        call free_subgrid_cell(cell)
        cell%n_tri = n_tri
        if (n_tri <= 0) return

        allocate(cell%tris(n_tri))
        cell%area_total = 0.0_real64
        cell%z_min = 1.0e30_real64
        cell%z_max = -1.0e30_real64
        sum_zm = 0.0_real64

        do i = 1, n_tri
            a = z1(i); b = z2(i); c = z3(i)
            call sort3(a, b, c)
            cell%tris(i)%z1 = a
            cell%tris(i)%z2 = b
            cell%tris(i)%z3 = c
            cell%tris(i)%area = max(0.0_real64, tri_area(i))
            cell%area_total = cell%area_total + cell%tris(i)%area
            cell%z_min = min(cell%z_min, a)
            cell%z_max = max(cell%z_max, c)
            sum_zm = sum_zm + cell%tris(i)%area * (a + b + c) / 3.0_real64
        end do
        if (cell%area_total > 0.0_real64) then
            cell%z_mean = sum_zm / cell%area_total
        end if
    end subroutine init_subgrid_cell_tris

    !> Convert an (nx+1) x (ny+1) subgrid DEM elevation raster over a cell into exact TIN triangles.
    subroutine build_subgrid_cell_from_dem_grid(nx, ny, dx, dy, z_nodes, cell)
        integer, intent(in) :: nx, ny
        real(real64), intent(in) :: dx, dy
        real(real64), intent(in) :: z_nodes(nx + 1, ny + 1)
        type(gp_subgrid_cell_t), intent(out) :: cell
        integer :: n_tri, ix, iy, idx
        real(real64) :: tri_a
        real(real64), allocatable :: z1(:), z2(:), z3(:), areas(:)

        n_tri = 2 * nx * ny
        allocate(z1(n_tri), z2(n_tri), z3(n_tri), areas(n_tri))
        tri_a = 0.5_real64 * dx * dy
        idx = 0
        do iy = 1, ny
            do ix = 1, nx
                idx = idx + 1
                z1(idx) = z_nodes(ix, iy)
                z2(idx) = z_nodes(ix + 1, iy)
                z3(idx) = z_nodes(ix + 1, iy + 1)
                areas(idx) = tri_a

                idx = idx + 1
                z1(idx) = z_nodes(ix, iy)
                z2(idx) = z_nodes(ix + 1, iy + 1)
                z3(idx) = z_nodes(ix, iy + 1)
                areas(idx) = tri_a
            end do
        end do
        call init_subgrid_cell_tris(cell, n_tri, z1, z2, z3, areas)
        deallocate(z1, z2, z3, areas)
    end subroutine build_subgrid_cell_from_dem_grid

    pure subroutine eval_tri_vol_aw(z1, z2, z3, area, wse, vol, aw)
        real(real64), intent(in) :: z1, z2, z3, area, wse
        real(real64), intent(out) :: vol, aw
        real(real64) :: dz1, dz21, dz31, dz3, dz32, a_dry, z_mean

        if (area <= 0.0_real64 .or. wse <= z1) then
            vol = 0.0_real64
            aw = 0.0_real64
            return
        end if

        if (wse >= z3) then
            z_mean = (z1 + z2 + z3) / 3.0_real64
            vol = area * (wse - z_mean)
            aw = area
        else if (wse <= z2) then
            dz1 = wse - z1
            dz21 = z2 - z1
            dz31 = z3 - z1
            aw = area * (dz1 * dz1) / (dz21 * dz31)
            vol = (area * dz1 * dz1 * dz1) / (3.0_real64 * dz21 * dz31)
        else
            dz3 = z3 - wse
            dz32 = z3 - z2
            dz31 = z3 - z1
            a_dry = area * (dz3 * dz3) / (dz32 * dz31)
            aw = area - a_dry
            z_mean = (z1 + z2 + z3) / 3.0_real64
            vol = area * (wse - z_mean) + (area * dz3 * dz3 * dz3) / (3.0_real64 * dz32 * dz31)
        end if
    end subroutine eval_tri_vol_aw

    pure subroutine eval_subgrid_cell_exact(cell, wse, vol, aw)
        type(gp_subgrid_cell_t), intent(in) :: cell
        real(real64), intent(in) :: wse
        real(real64), intent(out) :: vol, aw
        integer :: i
        real(real64) :: v_t, a_t

        vol = 0.0_real64
        aw = 0.0_real64
        do i = 1, cell%n_tri
            call eval_tri_vol_aw(cell%tris(i)%z1, cell%tris(i)%z2, cell%tris(i)%z3, &
                cell%tris(i)%area, wse, v_t, a_t)
            vol = vol + v_t
            aw = aw + a_t
        end do
    end subroutine eval_subgrid_cell_exact

    subroutine preprocess_subgrid_cell(cell, z0, dz, nz_uniform, include_kinks)
        type(gp_subgrid_cell_t), intent(inout) :: cell
        real(real64), intent(in) :: z0, dz
        integer, intent(in) :: nz_uniform
        logical, intent(in) :: include_kinks

        integer :: n_cap, n_z, k, i
        real(real64), allocatable :: z_work(:)

        if (allocated(cell%z_tab)) deallocate(cell%z_tab)
        if (allocated(cell%vol_tab)) deallocate(cell%vol_tab)
        if (allocated(cell%aw_tab)) deallocate(cell%aw_tab)

        n_cap = max(2, nz_uniform)
        if (include_kinks) n_cap = n_cap + 3 * cell%n_tri
        allocate(z_work(n_cap))

        n_z = 0
        do k = 1, max(2, nz_uniform)
            n_z = n_z + 1
            z_work(n_z) = z0 + real(k - 1, real64) * dz
        end do
        if (include_kinks) then
            do i = 1, cell%n_tri
                z_work(n_z + 1) = cell%tris(i)%z1
                z_work(n_z + 2) = cell%tris(i)%z2
                z_work(n_z + 3) = cell%tris(i)%z3
                n_z = n_z + 3
            end do
        end if
        call sort_unique_vals(n_z, z_work, 1.0e-12_real64)

        cell%nz_tab = n_z
        allocate(cell%z_tab(n_z), cell%vol_tab(n_z), cell%aw_tab(n_z))
        cell%z_tab(1:n_z) = z_work(1:n_z)
        do k = 1, n_z
            call eval_subgrid_cell_exact(cell, cell%z_tab(k), cell%vol_tab(k), cell%aw_tab(k))
        end do
        deallocate(z_work)
    end subroutine preprocess_subgrid_cell

    !> Evaluate C1 Hermite cubic interpolation on preprocessed (z_tab, vol_tab, aw_tab)
    !> so dV_tab/dz == Aw_tab(z) identically across every table bracket.
    pure subroutine eval_subgrid_cell_table(cell, wse, vol, aw)
        type(gp_subgrid_cell_t), intent(in) :: cell
        real(real64), intent(in) :: wse
        real(real64), intent(out) :: vol, aw
        integer :: lo, hi, mid, k
        real(real64) :: h, t, t2, t3, h00, h10, h01, h11
        real(real64) :: dh00, dh10, dh01, dh11, v0, v1, m0, m1

        if (cell%nz_tab <= 0) then
            call eval_subgrid_cell_exact(cell, wse, vol, aw)
            return
        end if

        if (wse <= cell%z_tab(1)) then
            vol = 0.0_real64
            aw = 0.0_real64
            return
        end if

        if (wse >= cell%z_tab(cell%nz_tab)) then
            k = cell%nz_tab
            vol = cell%vol_tab(k) + cell%aw_tab(k) * (wse - cell%z_tab(k))
            aw = cell%aw_tab(k)
            return
        end if

        lo = 1
        hi = cell%nz_tab
        do while (hi - lo > 1)
            mid = (lo + hi) / 2
            if (cell%z_tab(mid) <= wse) then
                lo = mid
            else
                hi = mid
            end if
        end do

        h = cell%z_tab(lo + 1) - cell%z_tab(lo)
        if (h <= 1.0e-15_real64) then
            vol = cell%vol_tab(lo)
            aw = cell%aw_tab(lo)
            return
        end if

        t = (wse - cell%z_tab(lo)) / h
        t2 = t * t
        t3 = t2 * t

        h00 = 2.0_real64 * t3 - 3.0_real64 * t2 + 1.0_real64
        h10 = t3 - 2.0_real64 * t2 + t
        h01 = -2.0_real64 * t3 + 3.0_real64 * t2
        h11 = t3 - t2

        dh00 = 6.0_real64 * t2 - 6.0_real64 * t
        dh10 = 3.0_real64 * t2 - 4.0_real64 * t + 1.0_real64
        dh01 = -6.0_real64 * t2 + 6.0_real64 * t
        dh11 = 3.0_real64 * t2 - 2.0_real64 * t

        v0 = cell%vol_tab(lo)
        v1 = cell%vol_tab(lo + 1)
        m0 = cell%aw_tab(lo)
        m1 = cell%aw_tab(lo + 1)

        vol = h00 * v0 + h10 * h * m0 + h01 * v1 + h11 * h * m1
        aw = (dh00 * v0 + dh01 * v1) / h + dh10 * m0 + dh11 * m1
        aw = max(0.0_real64, min(cell%area_total, aw))
    end subroutine eval_subgrid_cell_table

    subroutine init_subgrid_face(face, cell_l, cell_r, dx_dist, unit_sys, n_pts, s, z, seg_n)
        type(gp_subgrid_face_t), intent(out) :: face
        integer, intent(in) :: cell_l, cell_r, unit_sys, n_pts
        real(real64), intent(in) :: dx_dist, s(n_pts), z(n_pts), seg_n(max(1, n_pts - 1))

        call free_subgrid_face(face)
        face%cell_l = cell_l
        face%cell_r = cell_r
        face%dx_dist = max(1.0e-6_real64, dx_dist)
        face%unit_sys = unit_sys
        face%n_pts = n_pts
        if (n_pts < 2) return

        allocate(face%s(n_pts), face%z(n_pts), face%seg_n(n_pts - 1))
        face%s(1:n_pts) = s(1:n_pts)
        face%z(1:n_pts) = z(1:n_pts)
        face%seg_n(1:n_pts - 1) = max(1.0e-6_real64, seg_n(1:n_pts - 1))
        face%length_total = abs(s(n_pts) - s(1))
        face%z_min = minval(z(1:n_pts))
        face%z_max = maxval(z(1:n_pts))
    end subroutine init_subgrid_face

    pure subroutine eval_subgrid_face_exact(face, wse, af, pf, wf, kf)
        type(gp_subgrid_face_t), intent(in) :: face
        real(real64), intent(in) :: wse
        real(real64), intent(out) :: af, pf, wf, kf

        integer :: i
        real(real64) :: w_s, a_s, p_s, pan_a, pan_p, pan_n, kn, r_pan

        af = 0.0_real64
        pf = 0.0_real64
        wf = 0.0_real64
        kf = 0.0_real64
        if (face%n_pts < 2 .or. wse <= face%z_min) return

        kn = get_kn(face%unit_sys)
        pan_a = 0.0_real64
        pan_p = 0.0_real64
        pan_n = face%seg_n(1)

        do i = 1, face%n_pts - 1
            if (abs(face%seg_n(i) - pan_n) > 1.0e-9_real64) then
                if (pan_a > 1.0e-14_real64 .and. pan_p > 1.0e-14_real64) then
                    r_pan = pan_a / pan_p
                    kf = kf + (kn / pan_n) * pan_a * (r_pan**(2.0_real64 / 3.0_real64))
                end if
                pan_a = 0.0_real64
                pan_p = 0.0_real64
                pan_n = face%seg_n(i)
            end if

            call accum_linear_subseg(face%s(i), face%z(i), face%s(i + 1), face%z(i + 1), &
                wse, w_s, a_s, p_s)
            af = af + a_s
            pf = pf + p_s
            wf = wf + w_s
            pan_a = pan_a + a_s
            pan_p = pan_p + p_s
        end do

        if (pan_a > 1.0e-14_real64 .and. pan_p > 1.0e-14_real64) then
            r_pan = pan_a / pan_p
            kf = kf + (kn / pan_n) * pan_a * (r_pan**(2.0_real64 / 3.0_real64))
        end if
    end subroutine eval_subgrid_face_exact

    subroutine preprocess_subgrid_face(face, z0, dz, nz_uniform, include_kinks)
        type(gp_subgrid_face_t), intent(inout) :: face
        real(real64), intent(in) :: z0, dz
        integer, intent(in) :: nz_uniform
        logical, intent(in) :: include_kinks

        integer :: n_cap, n_z, k
        real(real64), allocatable :: z_work(:)

        if (allocated(face%z_tab)) deallocate(face%z_tab)
        if (allocated(face%af_tab)) deallocate(face%af_tab)
        if (allocated(face%pf_tab)) deallocate(face%pf_tab)
        if (allocated(face%wf_tab)) deallocate(face%wf_tab)
        if (allocated(face%kf_tab)) deallocate(face%kf_tab)

        n_cap = max(2, nz_uniform)
        if (include_kinks) n_cap = n_cap + face%n_pts
        allocate(z_work(n_cap))

        n_z = 0
        do k = 1, max(2, nz_uniform)
            n_z = n_z + 1
            z_work(n_z) = z0 + real(k - 1, real64) * dz
        end do
        if (include_kinks) then
            do k = 1, face%n_pts
                n_z = n_z + 1
                z_work(n_z) = face%z(k)
            end do
        end if
        call sort_unique_vals(n_z, z_work, 1.0e-12_real64)

        face%nz_tab = n_z
        allocate(face%z_tab(n_z), face%af_tab(n_z), face%pf_tab(n_z), &
            face%wf_tab(n_z), face%kf_tab(n_z))
        face%z_tab(1:n_z) = z_work(1:n_z)
        do k = 1, n_z
            call eval_subgrid_face_exact(face, face%z_tab(k), face%af_tab(k), &
                face%pf_tab(k), face%wf_tab(k), face%kf_tab(k))
        end do
        deallocate(z_work)
    end subroutine preprocess_subgrid_face

    pure subroutine eval_subgrid_face_table(face, wse, af, pf, wf, kf)
        type(gp_subgrid_face_t), intent(in) :: face
        real(real64), intent(in) :: wse
        real(real64), intent(out) :: af, pf, wf, kf
        integer :: lo, hi, mid, k
        real(real64) :: h, t

        if (face%nz_tab <= 0) then
            call eval_subgrid_face_exact(face, wse, af, pf, wf, kf)
            return
        end if

        if (wse <= face%z_tab(1)) then
            af = 0.0_real64; pf = 0.0_real64; wf = 0.0_real64; kf = 0.0_real64
            return
        end if
        if (wse >= face%z_tab(face%nz_tab)) then
            k = face%nz_tab
            af = face%af_tab(k) + face%wf_tab(k) * (wse - face%z_tab(k))
            pf = face%pf_tab(k)
            wf = face%wf_tab(k)
            if (face%af_tab(k) > 1.0e-14_real64) then
                kf = face%kf_tab(k) * ((af / face%af_tab(k))**(5.0_real64 / 3.0_real64))
            else
                kf = 0.0_real64
            end if
            return
        end if

        lo = 1; hi = face%nz_tab
        do while (hi - lo > 1)
            mid = (lo + hi) / 2
            if (face%z_tab(mid) <= wse) then
                lo = mid
            else
                hi = mid
            end if
        end do

        h = face%z_tab(lo + 1) - face%z_tab(lo)
        t = (wse - face%z_tab(lo)) / max(h, 1.0e-15_real64)
        af = face%af_tab(lo) + t * (face%af_tab(lo + 1) - face%af_tab(lo))
        pf = face%pf_tab(lo) + t * (face%pf_tab(lo + 1) - face%pf_tab(lo))
        wf = face%wf_tab(lo) + t * (face%wf_tab(lo + 1) - face%wf_tab(lo))
        kf = face%kf_tab(lo) + t * (face%kf_tab(lo + 1) - face%kf_tab(lo))
    end subroutine eval_subgrid_face_table

    subroutine apply_jac_operator(ncells, nfaces, faces, aw_diag, cf, act_l, act_r, dt, x, y)
        integer, intent(in) :: ncells, nfaces
        type(gp_subgrid_face_t), intent(in) :: faces(nfaces)
        real(real64), intent(in) :: aw_diag(ncells), cf(nfaces), dt, x(ncells)
        logical, intent(in) :: act_l(nfaces), act_r(nfaces)
        real(real64), intent(out) :: y(ncells)
        integer :: c, f, cl, cr
        real(real64) :: dx_l, dx_r, qf

        do c = 1, ncells
            y(c) = aw_diag(c) * x(c)
        end do
        do f = 1, nfaces
            cl = faces(f)%cell_l
            cr = faces(f)%cell_r
            if (cl >= 1 .and. cl <= ncells .and. cr >= 1 .and. cr <= ncells) then
                dx_l = 0.0_real64; dx_r = 0.0_real64
                if (act_l(f)) dx_l = x(cl)
                if (act_r(f)) dx_r = x(cr)
                qf = dt * cf(f) * (dx_l - dx_r)
                y(cl) = y(cl) + qf
                y(cr) = y(cr) - qf
            end if
        end do
    end subroutine apply_jac_operator

    subroutine solve_bicgstab_mmat(ncells, nfaces, faces, aw_diag, cf, act_l, act_r, dt, rhs, dz_sol)
        integer, intent(in) :: ncells, nfaces
        type(gp_subgrid_face_t), intent(in) :: faces(nfaces)
        real(real64), intent(in) :: aw_diag(ncells), cf(nfaces), dt, rhs(ncells)
        logical, intent(in) :: act_l(nfaces), act_r(nfaces)
        real(real64), intent(out) :: dz_sol(ncells)

        real(real64), allocatable :: r(:), rhat(:), p(:), v(:), s(:), t(:), y(:), z(:), inv_d(:)
        integer :: c, f, cl, cr, it
        real(real64) :: rho, rho_old, alpha, omega, beta, r_norm, rhs_norm, rhat_v, tt

        allocate(r(ncells), rhat(ncells), p(ncells), v(ncells), s(ncells), &
            t(ncells), y(ncells), z(ncells), inv_d(ncells))
        dz_sol = 0.0_real64
        r = rhs
        rhat = rhs
        p = 0.0_real64
        v = 0.0_real64

        do c = 1, ncells
            inv_d(c) = aw_diag(c)
        end do
        do f = 1, nfaces
            cl = faces(f)%cell_l
            cr = faces(f)%cell_r
            if (cl >= 1 .and. cl <= ncells .and. cr >= 1 .and. cr <= ncells) then
                if (act_l(f)) inv_d(cl) = inv_d(cl) + dt * cf(f)
                if (act_r(f)) inv_d(cr) = inv_d(cr) + dt * cf(f)
            end if
        end do
        do c = 1, ncells
            if (inv_d(c) > 1.0e-18_real64) then
                inv_d(c) = 1.0_real64 / inv_d(c)
            else
                inv_d(c) = 0.0_real64
            end if
        end do

        rhs_norm = sqrt(sum(rhs * rhs))
        if (rhs_norm <= 1.0e-16_real64) then
            deallocate(r, rhat, p, v, s, t, y, z, inv_d)
            return
        end if

        rho_old = 1.0_real64
        alpha = 1.0_real64
        omega = 1.0_real64

        do it = 1, max(80, 6 * ncells)
            rho = sum(rhat * r)
            if (abs(rho) <= 1.0e-32_real64) exit
            if (it == 1) then
                p = r
            else
                if (abs(omega) <= 1.0e-32_real64) exit
                beta = (rho / rho_old) * (alpha / omega)
                p = r + beta * (p - omega * v)
            end if
            y = inv_d * p
            call apply_jac_operator(ncells, nfaces, faces, aw_diag, cf, act_l, act_r, dt, y, v)
            rhat_v = sum(rhat * v)
            if (abs(rhat_v) <= 1.0e-32_real64) exit
            alpha = rho / rhat_v
            s = r - alpha * v
            if (sqrt(sum(s * s)) <= 1.0e-15_real64 * max(1.0_real64, rhs_norm)) then
                dz_sol = dz_sol + alpha * y
                exit
            end if
            z = inv_d * s
            call apply_jac_operator(ncells, nfaces, faces, aw_diag, cf, act_l, act_r, dt, z, t)
            tt = sum(t * t)
            if (tt <= 1.0e-32_real64) then
                dz_sol = dz_sol + alpha * y
                exit
            end if
            omega = sum(t * s) / tt
            dz_sol = dz_sol + alpha * y + omega * z
            r = s - omega * t
            r_norm = sqrt(sum(r * r))
            if (r_norm <= 1.0e-15_real64 * max(1.0_real64, rhs_norm)) exit
            rho_old = rho
        end do

        deallocate(r, rhat, p, v, s, t, y, z, inv_d)
    end subroutine solve_bicgstab_mmat

    subroutine eval_step_residual(ncells, cells, nfaces, faces, dt, q_ext, v_old, cf, &
            wse, v_cur, aw_cur, res, norm2_res)
        integer, intent(in) :: ncells, nfaces
        type(gp_subgrid_cell_t), intent(in) :: cells(ncells)
        type(gp_subgrid_face_t), intent(in) :: faces(nfaces)
        real(real64), intent(in) :: dt, q_ext(ncells), v_old(ncells), cf(nfaces), wse(ncells)
        real(real64), intent(out) :: v_cur(ncells), aw_cur(ncells), res(ncells), norm2_res
        integer :: c, f, cl, cr
        real(real64) :: hl, hr, qf

        do c = 1, ncells
            call eval_subgrid_cell_table(cells(c), wse(c), v_cur(c), aw_cur(c))
            res(c) = v_cur(c) - v_old(c) - dt * q_ext(c)
        end do
        do f = 1, nfaces
            cl = faces(f)%cell_l
            cr = faces(f)%cell_r
            if (cl >= 1 .and. cl <= ncells .and. cr >= 1 .and. cr <= ncells) then
                hl = max(0.0_real64, wse(cl) - faces(f)%z_min)
                hr = max(0.0_real64, wse(cr) - faces(f)%z_min)
                qf = dt * cf(f) * (hl - hr)
                res(cl) = res(cl) + qf
                res(cr) = res(cr) - qf
            end if
        end do
        norm2_res = sqrt(sum(res * res))
    end subroutine eval_step_residual

    !> Advance one volume-conservative semi-implicit hydrostatic 2D subgrid step
    !> solving V_c(z_c^{n+1}) - V_c(z_c^n) + dt * sum_f s_{c,f} C_f (h_L^+ - h_R^+) = dt * q_ext_c.
    subroutine step_subgrid_hydrostatic_2d(ncells, cells, nfaces, faces, dt, q_ext, wse, &
            vol_out, max_newton_res, vol_bal_rel_err, ierr)
        integer, intent(in) :: ncells, nfaces
        type(gp_subgrid_cell_t), intent(in) :: cells(ncells)
        type(gp_subgrid_face_t), intent(in) :: faces(nfaces)
        real(real64), intent(in) :: dt, q_ext(ncells)
        real(real64), intent(inout) :: wse(ncells)
        real(real64), intent(out) :: vol_out(ncells), max_newton_res, vol_bal_rel_err
        integer, intent(out) :: ierr

        real(real64), allocatable :: v_old(:), v_cur(:), aw_cur(:), cf(:), res(:), dz(:)
        real(real64), allocatable :: wse_try(:), v_try(:), aw_try(:), res_try(:)
        logical, allocatable :: act_l(:), act_r(:)
        integer :: c, f, cl, cr, out_it, in_it, ls_it
        real(real64) :: zf, af, pf, wf, kf, dz_face, lam, norm2_cur, norm2_try
        real(real64) :: v_probe, aw_dum, v_init_sum, v_final_sum, v_in_sum, denom, max_res

        ierr = 0
        max_newton_res = 0.0_real64
        vol_bal_rel_err = 0.0_real64
        if (ncells <= 0 .or. dt <= 0.0_real64) then
            ierr = 1
            return
        end if

        allocate(v_old(ncells), v_cur(ncells), aw_cur(ncells), cf(max(1, nfaces)), &
            res(ncells), dz(ncells), wse_try(ncells), v_try(ncells), aw_try(ncells), &
            res_try(ncells), act_l(max(1, nfaces)), act_r(max(1, nfaces)))

        v_init_sum = 0.0_real64
        do c = 1, ncells
            call eval_subgrid_cell_table(cells(c), wse(c), v_old(c), aw_cur(c))
            v_init_sum = v_init_sum + v_old(c)
        end do

        ! Outer Picard updates face conveyance & diffusion slope; inner damped Newton solves V(z) nonlinearly
        do out_it = 1, 6
            do f = 1, nfaces
                cl = faces(f)%cell_l
                cr = faces(f)%cell_r
                if (cl >= 1 .and. cl <= ncells .and. cr >= 1 .and. cr <= ncells) then
                    zf = max(wse(cl), wse(cr))
                    call eval_subgrid_face_table(faces(f), zf, af, pf, wf, kf)
                    dz_face = max(abs(max(0.0_real64, wse(cl) - faces(f)%z_min) - &
                                      max(0.0_real64, wse(cr) - faces(f)%z_min)), 1.0e-4_real64)
                    cf(f) = kf / sqrt(dz_face * faces(f)%dx_dist)
                else
                    cf(f) = 0.0_real64
                end if
            end do

            do in_it = 1, 60
                call eval_step_residual(ncells, cells, nfaces, faces, dt, q_ext, v_old, cf, &
                    wse, v_cur, aw_cur, res, norm2_cur)
                max_res = maxval(abs(res))
                if (max_res <= 1.0e-15_real64 * max(1.0_real64, v_init_sum)) exit

                do f = 1, nfaces
                    cl = faces(f)%cell_l
                    cr = faces(f)%cell_r
                    act_l(f) = .false.; act_r(f) = .false.
                    if (cl >= 1 .and. cl <= ncells .and. cr >= 1 .and. cr <= ncells) then
                        act_l(f) = (wse(cl) > faces(f)%z_min)
                        act_r(f) = (wse(cr) > faces(f)%z_min)
                    end if
                end do

                do c = 1, ncells
                    if (aw_cur(c) < 1.0e-12_real64 * cells(c)%area_total) then
                        call eval_subgrid_cell_table(cells(c), wse(c) + 0.01_real64, v_probe, aw_dum)
                        aw_cur(c) = max((v_probe - v_cur(c)) / 0.01_real64, &
                            1.0e-12_real64 * cells(c)%area_total)
                    end if
                end do

                call solve_bicgstab_mmat(ncells, nfaces, faces, aw_cur, cf, act_l, act_r, dt, -res, dz)

                lam = 1.0_real64
                do ls_it = 1, 10
                    do c = 1, ncells
                        wse_try(c) = max(cells(c)%z_min, wse(c) + lam * dz(c))
                    end do
                    call eval_step_residual(ncells, cells, nfaces, faces, dt, q_ext, v_old, cf, &
                        wse_try, v_try, aw_try, res_try, norm2_try)
                    if (norm2_try <= norm2_cur * (1.0_real64 - 1.0e-6_real64 * lam) .or. ls_it == 10) then
                        wse = wse_try
                        exit
                    end if
                    lam = 0.5_real64 * lam
                end do
            end do
        end do

        call eval_step_residual(ncells, cells, nfaces, faces, dt, q_ext, v_old, cf, &
            wse, vol_out, aw_cur, res, norm2_cur)
        max_newton_res = maxval(abs(res))

        v_final_sum = 0.0_real64
        v_in_sum = 0.0_real64
        do c = 1, ncells
            if (ieee_is_nan(wse(c)) .or. ieee_is_nan(vol_out(c)) .or. .not. ieee_is_finite(wse(c))) then
                ierr = 2
            end if
            v_final_sum = v_final_sum + vol_out(c)
            v_in_sum = v_in_sum + dt * q_ext(c)
        end do

        denom = max(v_init_sum, abs(v_in_sum), 1.0_real64)
        vol_bal_rel_err = abs(v_final_sum - v_init_sum - v_in_sum) / denom

        deallocate(v_old, v_cur, aw_cur, cf, res, dz, wse_try, v_try, aw_try, res_try, act_l, act_r)
    end subroutine step_subgrid_hydrostatic_2d

end module geom_preprocess_htab_subgrid_engine
