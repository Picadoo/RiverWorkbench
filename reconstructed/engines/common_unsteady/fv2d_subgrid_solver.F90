module fv2d_subgrid_solver
  use iso_c_binding
  use iso_fortran_env, only: real64, real32, int32
  use unsteady_hdf5_mod
  use bfile_parser
  use unet1d_solver, only: gate_grp_t, gate_flow_sub
  use pipes_lava_driver, only: init_pipe_2d_coupling, &
       eval_pipe_inlet_capture, p2d_active, p2d_n_conn, p2d_n_steps, &
       p2d_conn_node, p2d_conn_area, p2d_conn_cell, p2d_inlet_q, subgrid_face_properties
#ifdef RAS_WITH_SEDIMENT
  use sed_unsteady_io, only: sed_sim_cfg_t
  use sed_2d_unsteady
#endif
  implicit none

  type :: internal_gate_t
    type(gate_grp_t) :: gate
    character(len=32) :: connection
    integer, allocatable :: head(:), tail(:)
    real(c_float), allocatable :: history(:,:)
  end type internal_gate_t

  interface
    pure real(c_double) function dwe_face_level(left, right, bed_left, bed_right, sill) bind(C)
      import :: c_double
      real(c_double), value :: left, right, bed_left, bed_right, sill
    end function dwe_face_level

    pure real(c_double) function subgrid_face_level(equation, left, right, bed_left, bed_right, sill) bind(C)
      import :: c_double, c_int32_t
      integer(c_int32_t), value :: equation
      real(c_double), value :: left, right, bed_left, bed_right, sill
    end function subgrid_face_level

    integer(c_int32_t) function win32_par_get_threads() bind(C, name='win32_par_get_threads')
      import :: c_int32_t
    end function win32_par_get_threads

    subroutine win32_par_set_threads(n) bind(C, name='win32_par_set_threads')
      import :: c_int32_t
      integer(c_int32_t), value :: n
    end subroutine win32_par_set_threads

    subroutine win32_par_csr_spmv_dot(n_act, act_list, ia, ja, a, p, v, denom_out) &
         bind(C, name='win32_par_csr_spmv_dot')
      import :: c_int32_t, c_double
      integer(c_int32_t), value :: n_act
      integer(c_int32_t), intent(in) :: act_list(*), ia(*), ja(*)
      real(c_double), intent(in) :: a(*), p(*)
      real(c_double), intent(inout) :: v(*)
      real(c_double), intent(out) :: denom_out
    end subroutine win32_par_csr_spmv_dot

    subroutine win32_par_pcg_axpy_norm(n_act, act_list, alpha, p, v, x, r, rnorm_out) &
         bind(C, name='win32_par_pcg_axpy_norm')
      import :: c_int32_t, c_double
      integer(c_int32_t), value :: n_act
      integer(c_int32_t), intent(in) :: act_list(*)
      real(c_double), value :: alpha
      real(c_double), intent(in) :: p(*), v(*)
      real(c_double), intent(inout) :: x(*), r(*)
      real(c_double), intent(out) :: rnorm_out
    end subroutine win32_par_pcg_axpy_norm

    subroutine win32_par_pcg_z_dot(n_act, act_list, diag_inv, r, z, rho_out) &
         bind(C, name='win32_par_pcg_z_dot')
      import :: c_int32_t, c_double
      integer(c_int32_t), value :: n_act
      integer(c_int32_t), intent(in) :: act_list(*)
      real(c_double), intent(in) :: diag_inv(*), r(*)
      real(c_double), intent(inout) :: z(*)
      real(c_double), intent(out) :: rho_out
    end subroutine win32_par_pcg_z_dot

    subroutine win32_par_pcg_p_upd(n_act, act_list, beta, z, p) &
         bind(C, name='win32_par_pcg_p_upd')
      import :: c_int32_t, c_double
      integer(c_int32_t), value :: n_act
      integer(c_int32_t), intent(in) :: act_list(*)
      real(c_double), value :: beta
      real(c_double), intent(in) :: z(*)
      real(c_double), intent(inout) :: p(*)
    end subroutine win32_par_pcg_p_upd

    subroutine win32_par_eval_2d_faces(nfaces, eq_set_2d, non_newt, has_sed, &
         phi_u, g_acc, dt, theta_2d, default_n, visc_k, yield_stress, &
         f_cells, is_internal_i32, z_vec, cell_min_z, dz_bed_cell, &
         f_minz, f_dist, f_nlen, fa_info, fa_vals, &
         u_elm_rhs, u_face_t, u_face_iter, out_cf, out_qf, out_area, out_act) &
         bind(C, name='win32_par_eval_2d_faces')
      import :: c_int32_t, c_double
      integer(c_int32_t), value :: nfaces, eq_set_2d, non_newt, has_sed
      real(c_double), value :: phi_u, g_acc, dt, theta_2d, default_n, visc_k, yield_stress
      integer(c_int32_t), intent(in) :: f_cells(*), is_internal_i32(*), fa_info(*)
      real(c_double), intent(in) :: z_vec(*), cell_min_z(*), dz_bed_cell(*), f_minz(*), f_dist(*)
      real(c_double), intent(in) :: f_nlen(*), fa_vals(*), u_elm_rhs(*), u_face_t(*)
      real(c_double), intent(in) :: u_face_iter(*)
      real(c_double), intent(inout) :: out_cf(*), out_qf(*), out_area(*)
      integer(c_int32_t), intent(inout) :: out_act(*)
    end subroutine win32_par_eval_2d_faces

    subroutine win32_par_eval_2d_cells(nreal, has_sed, dt, rain_fts, &
         ve_info, ve_vals, cell_surf, cell_min_z, cell_eff_minz, dz_bed_cell, &
         z_iter, vol_prev, csr_diag, csr_a, rhs, act_i32) &
         bind(C, name='win32_par_eval_2d_cells')
      import :: c_int32_t, c_double
      integer(c_int32_t), value :: nreal, has_sed
      real(c_double), value :: dt, rain_fts
      integer(c_int32_t), intent(in) :: ve_info(*), csr_diag(*)
      real(c_double), intent(in) :: ve_vals(*), cell_surf(*), cell_min_z(*), cell_eff_minz(*)
      real(c_double), intent(in) :: dz_bed_cell(*), z_iter(*), vol_prev(*)
      real(c_double), intent(inout) :: csr_a(*), rhs(*)
      integer(c_int32_t), intent(inout) :: act_i32(*)
    end subroutine win32_par_eval_2d_cells

    subroutine win32_par_test_axpb(n, a, b, x, y, sum_out) &
         bind(C, name='win32_par_test_axpb')
      import :: c_int32_t, c_double
      integer(c_int32_t), value :: n
      real(c_double), value :: a, b
      real(c_double), intent(in) :: x(*)
      real(c_double), intent(inout) :: y(*)
      real(c_double), intent(out) :: sum_out
    end subroutine win32_par_test_axpb
  end interface

contains

  subroutine cell_vol_area_2d(i, ve_info, ve_vals, surf_area, z_min, z, vol, a_wet, mixing_area)
    integer, intent(in) :: i
    integer(c_int32_t), intent(in) :: ve_info(:, :)
    real(real64), intent(in) :: ve_vals(:, :), surf_area, z_min, z
    real(real64), intent(out) :: vol, a_wet
    real(real64), optional, intent(out) :: mixing_area
    integer :: i0, np, lo, hi, mid, next
    real(real64) :: z0, z1, v0, v1, w, next_area

    if (present(mixing_area)) mixing_area = max(1.0d-6, surf_area)
    i0 = ve_info(1, i) + 1
    np = ve_info(2, i)
    if (np < 2) then
      a_wet = max(1.0d-6, surf_area)
      if (z <= z_min) then
        vol = 0.0d0
      else
        vol = a_wet * (z - z_min)
      end if
      return
    end if

    z0 = ve_vals(1, i0)
    z1 = ve_vals(1, i0 + np - 1)
    if (z <= z0) then
      vol = 0.0d0
      ! Right-hand derivative dV/dz of the first subgrid volume-elevation interval
      v0 = ve_vals(2, i0); v1 = ve_vals(2, i0 + 1)
      a_wet = max(1.0d-4 * surf_area, min(surf_area, (v1 - v0) / max(1.0d-6, ve_vals(1, i0 + 1) - z0)))
      return
    end if
    if (z >= z1) then
      a_wet = max(1.0d-6, surf_area)
      vol = ve_vals(2, i0 + np - 1) + a_wet * (z - z1)
      return
    end if

    lo = 1; hi = np
    do while (hi - lo > 1)
      mid = (lo + hi) / 2
      if (ve_vals(1, i0 + mid - 1) <= z) then
        lo = mid
      else
        hi = mid
      end if
    end do
    z0 = ve_vals(1, i0 + lo - 1); z1 = ve_vals(1, i0 + hi - 1)
    v0 = ve_vals(2, i0 + lo - 1); v1 = ve_vals(2, i0 + hi - 1)
    w = (z - z0) / max(1.0d-9, z1 - z0)
    vol = (1.0d0 - w) * v0 + w * v1
    a_wet = max(1.0d-4 * surf_area, min(surf_area, (v1 - v0) / max(1.0d-6, z1 - z0)))
    if (present(mixing_area)) then
      ! Continuity uses the interval slope. Depth for mixing uses the wetted
      ! plan area interpolated between the slopes at successive elevations.
      next_area = surf_area
      if (hi < np) then
        next = i0 + hi
        next_area = (ve_vals(2,next)-v1) / max(1.0d-6, ve_vals(1,next)-z1)
        next_area = max(1.0d-4*surf_area, min(surf_area, next_area))
      end if
      mixing_area = (1.0d0-w)*a_wet + w*next_area
    end if
  end subroutine cell_vol_area_2d

  real(real64) function cell_z_from_vol_2d(i, ve_info, ve_vals, surf_area, z_min, vol_target)
    integer, intent(in) :: i
    integer(c_int32_t), intent(in) :: ve_info(:, :)
    real(real64), intent(in) :: ve_vals(:, :), surf_area, z_min, vol_target
    integer :: i0, np, lo, hi, mid
    real(real64) :: v0, v1, z0, z1, w

    if (vol_target <= 0.0d0) then
      cell_z_from_vol_2d = z_min
      return
    end if
    i0 = ve_info(1, i) + 1
    np = ve_info(2, i)
    if (np < 2) then
      cell_z_from_vol_2d = z_min + vol_target / max(1.0d-6, surf_area)
      return
    end if
    v0 = ve_vals(2, i0)
    v1 = ve_vals(2, i0 + np - 1)
    if (vol_target <= v0) then
      cell_z_from_vol_2d = ve_vals(1, i0)
      return
    end if
    if (vol_target >= v1) then
      cell_z_from_vol_2d = ve_vals(1, i0 + np - 1) + (vol_target - v1) / max(1.0d-6, surf_area)
      return
    end if
    lo = 1; hi = np
    do while (hi - lo > 1)
      mid = (lo + hi) / 2
      if (ve_vals(2, i0 + mid - 1) <= vol_target) then
        lo = mid
      else
        hi = mid
      end if
    end do
    v0 = ve_vals(2, i0 + lo - 1); v1 = ve_vals(2, i0 + hi - 1)
    z0 = ve_vals(1, i0 + lo - 1); z1 = ve_vals(1, i0 + hi - 1)
    w = (vol_target - v0) / max(1.0d-12, v1 - v0)
    cell_z_from_vol_2d = (1.0d0 - w) * z0 + w * z1
  end function cell_z_from_vol_2d

  subroutine face_props_2d(f, fa_info, fa_vals, f_len, default_n, zf, area_f, wp_f, mann_f, radius)
    integer, intent(in) :: f
    integer(c_int32_t), intent(in) :: fa_info(2,*)
    real(real64), intent(in) :: fa_vals(4,*), f_len, default_n, zf
    real(real64), intent(out) :: area_f, wp_f, mann_f
    real(real64), optional, intent(out) :: radius
    real(real64) :: hydraulic_radius

    call subgrid_face_properties(f-1, fa_info, fa_vals, f_len, default_n, zf, area_f, wp_f, mann_f, hydraulic_radius)
    if (present(radius)) radius = hydraulic_radius
  end subroutine face_props_2d

  subroutine build_2d_csr(nreal, nfaces, f_cells, is_internal, ia, ja, diag_pos, slot_LR, slot_RL)
    integer, intent(in) :: nreal, nfaces
    integer(c_int32_t), intent(in) :: f_cells(2, nfaces)
    logical, intent(in) :: is_internal(nfaces)
    integer(int32), allocatable, intent(out) :: ia(:), ja(:), diag_pos(:)
    integer, intent(out) :: slot_LR(nfaces), slot_RL(nfaces)

    integer, allocatable :: deg(:), cur(:)
    integer :: f, cL, cR, i, nnz, k, col

    allocate(deg(nreal), ia(nreal + 1), diag_pos(nreal), cur(nreal))
    deg = 1  ! diagonal entry per cell
    do f = 1, nfaces
      if (is_internal(f)) then
        cL = f_cells(1, f) + 1
        cR = f_cells(2, f) + 1
        if (cL /= cR) then
          deg(cL) = deg(cL) + 1
          deg(cR) = deg(cR) + 1
        end if
      end if
    end do

    ia(1) = 1
    do i = 1, nreal
      ia(i + 1) = ia(i) + deg(i)
    end do
    nnz = ia(nreal + 1) - 1
    allocate(ja(nnz))
    ja = 0

    ! First place diagonals at ia(i), then neighbors
    do i = 1, nreal
      diag_pos(i) = ia(i)
      ja(ia(i)) = i
      cur(i) = ia(i) + 1
    end do

    slot_LR = 0; slot_RL = 0
    do f = 1, nfaces
      if (is_internal(f)) then
        cL = f_cells(1, f) + 1
        cR = f_cells(2, f) + 1
        if (cL /= cR) then
          ! Check if edge already exists (avoid duplicate column in CSR if any)
          slot_LR(f) = 0
          do k = ia(cL) + 1, cur(cL) - 1
            if (ja(k) == cR) then; slot_LR(f) = k; exit; end if
          end do
          if (slot_LR(f) == 0) then
            slot_LR(f) = cur(cL)
            ja(cur(cL)) = cR
            cur(cL) = cur(cL) + 1
          end if

          slot_RL(f) = 0
          do k = ia(cR) + 1, cur(cR) - 1
            if (ja(k) == cL) then; slot_RL(f) = k; exit; end if
          end do
          if (slot_RL(f) == 0) then
            slot_RL(f) = cur(cR)
            ja(cur(cR)) = cL
            cur(cR) = cur(cR) + 1
          end if
        end if
      end if
    end do
    deallocate(deg, cur)
  end subroutine build_2d_csr

  ! HEC-RAS 2D User's Manual, External Boundary Conditions, "Use Initial Stage".
  ! A level pool can reach only cells connected through submerged faces.
  subroutine fill_initial_stage(stage, boundary_faces, face_cells, face_min, coverage, bed, level, &
                                ia, ja, sill, visited, queue)
    real(real64), intent(in) :: stage, face_min(:), coverage(:), bed(:), sill(:)
    integer, intent(in) :: boundary_faces(:)
    integer(int32), intent(in) :: face_cells(:,:), ia(:), ja(:)
    real(real64), intent(inout) :: level(:)
    logical, intent(out) :: visited(:)
    integer, intent(out) :: queue(:)
    integer :: i, face, cell, other, head, tail, slot

    visited = .false.
    tail = 0
    do i = 1, size(boundary_faces)
      face = boundary_faces(i)
      if (coverage(face) <= 0.d0 .or. face_min(face) >= stage) cycle
      cell = face_cells(1,face) + 1
      other = face_cells(2,face) + 1
      if (cell < 1 .or. cell > size(bed)) then
        cell = other
      else if (other >= 1 .and. other <= size(bed)) then
        cycle
      end if
      call enqueue(cell)
    end do

    head = 1
    do while (head <= tail)
      cell = queue(head)
      head = head + 1
      do slot = ia(cell) + 1, ia(cell+1) - 1
        if (sill(slot) < stage) call enqueue(ja(slot))
      end do
    end do
  contains
    subroutine enqueue(index)
      integer, intent(in) :: index
      if (index < 1 .or. index > size(bed)) return
      if (visited(index) .or. bed(index) >= stage .or. level(index) > stage) return
      visited(index) = .true.
      level(index) = stage
      tail = tail + 1
      queue(tail) = index
    end subroutine enqueue
  end subroutine fill_initial_stage

  subroutine compute_2d_grad_z(nreal, ntot, nfaces, f_cells, is_internal, cell_xy, crest, bed, z_vec, grad_invm, grad_rhs, grad_z)
    ! Limit the influence of a free overfall on the receiving cell by the
    ! ratio of overtopping head to the drop below the sill. This reaches
    ! full weight continuously when the midpoint stage clears the crest.
    integer, intent(in) :: nreal, ntot, nfaces
    integer(c_int32_t), intent(in) :: f_cells(2, nfaces)
    logical, intent(in) :: is_internal(nfaces)
    real(c_double), intent(in) :: cell_xy(2, ntot)
    real(real64), intent(in) :: crest(nfaces), bed(ntot), z_vec(ntot), grad_invm(3, nreal)
    real(real64), intent(out) :: grad_rhs(2, nreal), grad_z(2, nreal)
    integer :: f, cL, cR, i
    real(real64) :: dxc, dyc, dh, head, weight

    grad_rhs = 0.0d0
    do f = 1, nfaces
      if (.not. is_internal(f)) cycle
      cL = f_cells(1, f) + 1; cR = f_cells(2, f) + 1
      head = max(z_vec(cL), z_vec(cR)) - crest(f)
      if (head <= 0.0d0) cycle
      dxc = cell_xy(1, cR) - cell_xy(1, cL)
      dyc = cell_xy(2, cR) - cell_xy(2, cL)
      dh = (z_vec(cR) - z_vec(cL)) / max(1.0d-12, dxc*dxc + dyc*dyc)
      if (z_vec(cL) > bed(cL)) then
        weight = head / max(head, crest(f) - z_vec(cL))
        grad_rhs(:,cL) = grad_rhs(:,cL) + [dxc,dyc] * dh * weight
      end if
      if (z_vec(cR) > bed(cR)) then
        weight = head / max(head, crest(f) - z_vec(cR))
        grad_rhs(:,cR) = grad_rhs(:,cR) + [dxc,dyc] * dh * weight
      end if
    end do
    do i = 1, nreal
      if (grad_rhs(1, i) == 0.0d0 .and. grad_rhs(2, i) == 0.0d0) then
        grad_z(1, i) = 0.0d0
        grad_z(2, i) = 0.0d0
      else
        grad_z(1, i) = grad_invm(1, i) * grad_rhs(1, i) + grad_invm(2, i) * grad_rhs(2, i)
        grad_z(2, i) = grad_invm(2, i) * grad_rhs(1, i) + grad_invm(3, i) * grad_rhs(2, i)
      end if
    end do
  end subroutine compute_2d_grad_z

  subroutine add_stage_gradients(faces, cells, normals, spacing, sill, stage, inverse, gradient)
    integer, intent(in) :: faces(:)
    integer(int32), intent(in) :: cells(:,:)
    real(real64), intent(in) :: normals(:,:), spacing(:), sill(:), stage(:), inverse(:,:)
    real(real64), intent(inout) :: gradient(:,:)
    integer :: i, face, left, right, cell, ghost
    real(real64) :: slope(2)

    do i = 1, size(faces)
      face = faces(i)
      left = cells(1,face) + 1
      right = cells(2,face) + 1
      cell = min(left, right)
      ghost = max(left, right)
      if (cell < 1 .or. cell > size(gradient,2)) cycle
      if (ghost <= size(gradient,2) .or. ghost > size(stage)) cycle
      if (stage(ghost) <= sill(face)) cycle
      ! Both the normal and the stage difference change sign on reversal.
      slope = normals(1:2,face) * ((stage(right) - stage(left)) / spacing(face))
      gradient(1,cell) = gradient(1,cell) + dot_product(inverse(1:2,cell), slope)
      gradient(2,cell) = gradient(2,cell) + dot_product(inverse(2:3,cell), slope)
    end do
  end subroutine add_stage_gradients

  pure real(real64) function internal_face_zf(zL, zR, cminL, cminR, fmin)
    !! Semi-implicit shallow-water face approximation for submerged and free overfalls.
    !! - Dimensionless downstream brink-drop ratio p_drop = (fmin - cmin_dn)/(zmax - cmin_dn) in [0, 1]:
    !!   * Flat bed (fmin <= cmin_dn, p_drop = 0): pure upwind zf = zmax for all zmin >= fmin.
    !!   * Tall brink drop (fmin >> cmin_dn, p_drop -> 1): Rouse critical brink (2/3) at zmin = fmin,
    !!     ramping smoothly to full upwind (1.0) at subm = 0.5: alpha_sub = 1 - (1/3)*p_drop*(1 - 2*subm).
    !! - Cascade/free-brink face (zmin < fmin < zmax): strictly monotone, C0-continuous law
    !!   alpha_brink = fw*(0.5 + (a0 - 0.5)*fw)*(1 - 0.5*p_dn^2*(1 - fw)) where a0 = 1 - (1/3)*p_drop
    !!   and p_dn = (zmin - cmin_dn)/(fmin - cmin_dn) in [0, 1], connecting steep free-overfall
    !!   nappe (0.5*fw) continuously to a0 at zmin = fmin, blended with pooled-sill overflow p_sill^4 -> 1.
    real(real64), intent(in) :: zL, zR, cminL, cminR, fmin
    internal_face_zf = subgrid_face_level(2, zL, zR, cminL, cminR, fmin)
  end function internal_face_zf

  pure real(real64) function swe_elm_eddy_visc(u_star, h_f, d_lr, dt, d_long, c_smag, &
                                               dudx, dudy, dvdx, dvdy, filter_width) result(nu_t)
    !! Parabolic + Smagorinsky eddy viscosity (HEC-RAS 2D Hydraulic Reference Manual):
    !!   nu_t = D_L * u_* * h + (C_s * Delta)^2 * |S|
    !! capped by explicit parabolic stability limit 0.20 * d_lr^2 / dt.
    real(real64), intent(in) :: u_star, h_f, d_lr, dt, d_long, c_smag
    real(real64), intent(in) :: dudx, dudy, dvdx, dvdy
    real(real64), optional, intent(in) :: filter_width
    real(real64) :: strain, nu_par, nu_smag, nu_cap, width

    width = d_lr
    if (present(filter_width)) width = filter_width

    strain = sqrt(2.0d0 * dudx * dudx + 2.0d0 * dvdy * dvdy + (dudy + dvdx) * (dudy + dvdx))
    nu_par  = max(0.0d0, d_long) * max(0.0d0, u_star) * max(0.0d0, h_f)
    nu_smag = (max(0.0d0, c_smag) * max(1.0d-3, width)) ** 2 * strain
    nu_cap  = 0.20d0 * d_lr * d_lr / max(1.0d-4, dt)
    nu_t = min(nu_cap, nu_par + nu_smag)
  end function swe_elm_eddy_visc

  pure real(real64) function swe_elm_advect_face(u_n, u_t, nx, ny, d_lr, dt, &
                                                 u_cL, v_cL, u_cR, v_cR, &
                                                 dudx_up, dudy_up, dvdx_up, dvdy_up) result(u_b)
    !! Monotone (TVD-clamped) Eulerian-Lagrangian semi-Lagrangian backtracked normal velocity:
    !!   u_b = u_n - dt_eff * [ u_n * d(V.n)/dn + u_t * d(V.n)/dt ]
    !! clamped to the local cell-face normal velocity envelope [min(u_n, u_nL, u_nR), max(...)].
    real(real64), intent(in) :: u_n, u_t, nx, ny, d_lr, dt
    real(real64), intent(in) :: u_cL, v_cL, u_cR, v_cR
    real(real64), intent(in) :: dudx_up, dudy_up, dvdx_up, dvdy_up
    real(real64) :: v_mag, dt_eff, tx, ty, dun_dx, dun_dy, adv_dn, adv_dt
    real(real64) :: un_L, un_R, u_lo, u_hi

    v_mag = hypot(u_n, u_t)
    if (v_mag <= 1.0d-9 .or. dt <= 0.0d0 .or. d_lr <= 1.0d-9) then
      u_b = u_n
      return
    end if
    dt_eff = min(dt, d_lr / v_mag)
    tx = -ny
    ty =  nx
    dun_dx = dudx_up * nx + dvdx_up * ny
    dun_dy = dudy_up * nx + dvdy_up * ny
    adv_dn = dun_dx * nx + dun_dy * ny
    adv_dt = dun_dx * tx + dun_dy * ty
    u_b = u_n - dt_eff * (u_n * adv_dn + u_t * adv_dt)

    un_L = u_cL * nx + v_cL * ny
    un_R = u_cR * nx + v_cR * ny
    u_lo = min(u_n, min(un_L, un_R))
    u_hi = max(u_n, max(un_L, un_R))
    u_b = max(u_lo, min(u_hi, u_b))
  end function swe_elm_advect_face

  pure subroutine tangent_stencil(face, cell, info, faces, ends, normals, neighbors, weights)
    ! USACE Hydraulic Reference, Face-Tangential Velocity, eqs. 1-3.
    ! One C consists of this face and its two immediate neighbors in the cell.
    integer, intent(in) :: face, cell
    integer(int32), intent(in) :: info(:,:), faces(:,:), ends(:,:)
    real(real64), intent(in) :: normals(:,:)
    integer(int32), intent(out) :: neighbors(3)
    real(real64), intent(out) :: weights(3)
    integer :: j, edge, side
    real(real64) :: nx(3), ny(3), a, b, d, det

    neighbors = face
    weights = 0.0d0
    do j = info(1,cell)+1, info(1,cell)+info(2,cell)
      edge = faces(1,j)+1
      if (edge == face) cycle
      do side = 1, 2
        if (any(ends(:,edge) == ends(side,face))) neighbors(side+1) = edge
      end do
    end do
    if (any(neighbors(2:3) == face)) return
    nx = normals(1,neighbors)
    ny = normals(2,neighbors)
    a = dot_product(nx,nx)
    b = dot_product(nx,ny)
    d = dot_product(ny,ny)
    det = a*d - b*b
    if (det <= 1.0d-12*(a+d)**2) return
    weights = ((a*nx(1)+b*ny(1))*ny - (b*nx(1)+d*ny(1))*nx) / det
  end subroutine tangent_stencil

  pure real(real64) function face_tangent(normal, neighbors, weights) result(tangent)
    ! Each side contributes its projection from the face and its two
    ! vertex neighbors. The weights already include the two-sided average.
    real(real64), intent(in) :: normal(:), weights(3,2)
    integer(int32), intent(in) :: neighbors(3,2)
    tangent = dot_product(weights(:,1), normal(neighbors(:,1))) + &
              dot_product(weights(:,2), normal(neighbors(:,2)))
  end function face_tangent

  pure subroutine diffusion_flux(conveyance_over_distance, normal, tangent, head, theta, implicit_cf, explicit_q)
    real(real64), intent(in) :: conveyance_over_distance, normal, tangent, head, theta
    real(real64), intent(out) :: implicit_cf, explicit_q
    real(real64) :: slope, conductance
    slope = sqrt(normal**2 + tangent**2)
    ! Very flat pools still exchange water at slopes below 1e-5. Only
    ! regularize the near-zero denominator, including initially level faces.
    conductance = conveyance_over_distance / sqrt(max(1.0d-10, slope))
    implicit_cf = theta * conductance
    explicit_q = (1.0d0-theta) * conductance * head
  end subroutine diffusion_flux

  pure real(real64) function trace_elm_face(origin, dt, nreal, cell_info, cell_faces, face_cells, &
       ends, xy, normals, face_vel, vertex_vel, path_nodes) result(normal_velocity)
    ! Trace the characteristic across the actual mesh. The velocity on an edge
    ! is continuous between its midpoint and the two shared vertex values.
    integer, intent(in) :: origin, nreal
    integer(int32), intent(in) :: cell_info(:,:), cell_faces(:,:), face_cells(:,:), ends(:,:)
    real(real64), intent(in) :: dt, xy(:,:), normals(:,:), face_vel(:,:), vertex_vel(:,:)
    real(real64), optional, intent(in) :: path_nodes(:,:)
    integer :: cell, edge, neighbor, previous, k, first, last, hit, node, crossings
    real(real64) :: transported(2), hit_value(2)
    real(real64) :: position(2), velocity(2), offset(2), segment(2), crossing_velocity(2)
    real(real64) :: remaining, travel, distance_time, det, fraction, hit_fraction, weight, speed_ratio

    ! The trajectory uses the time-centered nodal field. The quantity
    ! transported along it is the old face velocity plus explicit forcing.
    transported = face_vel(:,origin)
    normal_velocity = dot_product(transported, normals(1:2,origin))
    velocity = transported
    if (present(path_nodes)) velocity = 0.5d0*(path_nodes(:,ends(1,origin)) + path_nodes(:,ends(2,origin)))
    cell = merge(face_cells(1,origin), face_cells(2,origin), dot_product(velocity,normals(1:2,origin)) >= 0.0d0) + 1
    if (cell < 1 .or. cell > nreal) return
    position = 0.5d0 * (xy(:,ends(1,origin)) + xy(:,ends(2,origin)))
    remaining = dt
    previous = origin
    do crossings = 1, size(face_cells,2)
      if (dot_product(velocity, velocity) < 1.0d-18) exit
      first = cell_info(1,cell) + 1
      last = first + cell_info(2,cell) - 1
      travel = huge(1.0d0)
      hit = 0
      do k = first, last
        edge = cell_faces(1,k) + 1
        if (edge == previous) cycle
        ! position - velocity*t = endpoint1 + fraction*(endpoint2-endpoint1)
        segment = xy(:,ends(2,edge)) - xy(:,ends(1,edge))
        det = velocity(1)*segment(2) - velocity(2)*segment(1)
        if (abs(det) < 1.0d-14) cycle
        offset = position - xy(:,ends(1,edge))
        distance_time = (offset(1)*segment(2) - offset(2)*segment(1)) / det
        if (distance_time <= 1.0d-10 .or. distance_time >= travel) cycle
        fraction = (velocity(1)*offset(2) - velocity(2)*offset(1)) / det
        if (fraction < -1.0d-8 .or. fraction > 1.0d0 + 1.0d-8) cycle
        travel = distance_time
        hit = edge
        hit_fraction = fraction
      end do
      if (hit == 0) exit
      node = ends(merge(1,2,hit_fraction < 0.5d0),hit)
      weight = min(1.0d0, abs(2.0d0*hit_fraction - 1.0d0))
      hit_value = face_vel(:,hit) + weight * (vertex_vel(:,node) - face_vel(:,hit))
      crossing_velocity = hit_value
      if (present(path_nodes)) then
        crossing_velocity = (1.0d0-hit_fraction)*path_nodes(:,ends(1,hit)) + hit_fraction*path_nodes(:,ends(2,hit))
      end if
      ! Euler backtracking (USACE RD-52, section 4.2.2). Update the travel
      ! direction at each crossing. Do not trace through a stagnation point.
      speed_ratio = dot_product(velocity, crossing_velocity) / dot_product(velocity, velocity)
      if (remaining <= travel .or. speed_ratio <= 0.0d0) then
        fraction = remaining / travel
        if (speed_ratio <= 0.0d0) fraction = min(fraction, 1.0d0 / (1.0d0 - speed_ratio))
        transported = transported + fraction * (hit_value - transported)
        exit
      end if
      neighbor = merge(face_cells(2,hit), face_cells(1,hit), face_cells(1,hit)+1 == cell) + 1
      position = position - travel * velocity
      remaining = remaining - travel
      transported = hit_value
      velocity = crossing_velocity
      if (neighbor < 1 .or. neighbor > nreal) then
        ! At a slip wall the characteristic can still travel tangentially
        ! for the rest of the time step. Stop at the end of the wall segment.
        if (abs(dot_product(velocity,normals(1:2,hit))) <= 1.0d-7*hypot(velocity(1),velocity(2))) then
          segment = xy(:,ends(2,hit)) - xy(:,ends(1,hit))
          hit_fraction = hit_fraction - remaining*dot_product(velocity,segment)/dot_product(segment,segment)
          hit_fraction = min(1.0d0,max(0.0d0,hit_fraction))
          node = ends(merge(1,2,hit_fraction < 0.5d0),hit)
          weight = abs(2.0d0*hit_fraction - 1.0d0)
          transported = face_vel(:,hit) + weight*(vertex_vel(:,node) - face_vel(:,hit))
        end if
        exit
      end if
      if (dot_product(velocity,normals(1:2,hit)) * merge(1,-1,face_cells(1,hit)+1 == cell) >= 0.0d0) exit
      previous = hit
      cell = neighbor
    end do
    normal_velocity = dot_product(transported, normals(1:2,origin))
  end function trace_elm_face

  subroutine reconstruct_2d_cell_vel(nreal, ntot, nfaces, f_cells, f_nlen, u_face, cell_min_z, z_vec, vel_invm, uc, vc)
    !! Least-squares reconstruction of 2D cell-center velocity vector (uc, vc) from face normal velocities.
    integer, intent(in) :: nreal, ntot, nfaces
    integer(c_int32_t), intent(in) :: f_cells(2, nfaces)
    real(real64), intent(in) :: f_nlen(3, nfaces), u_face(nfaces), cell_min_z(ntot), z_vec(ntot)
    real(real64), intent(in) :: vel_invm(3, nreal)
    real(real64), intent(out) :: uc(nreal), vc(nreal)
    real(real64) :: rhs_u(nreal), rhs_v(nreal), w_f, nx, ny, uf
    integer :: f, cL, cR, i

    rhs_u = 0.0d0
    rhs_v = 0.0d0
    do f = 1, nfaces
      uf = u_face(f)
      if (abs(uf) <= 1.0d-12) cycle
      nx = f_nlen(1, f)
      ny = f_nlen(2, f)
      w_f = max(1.0d-3, f_nlen(3, f))
      cL = f_cells(1, f) + 1
      cR = f_cells(2, f) + 1
      if (cL >= 1 .and. cL <= nreal) then
        rhs_u(cL) = rhs_u(cL) + w_f * nx * uf
        rhs_v(cL) = rhs_v(cL) + w_f * ny * uf
      end if
      if (cR >= 1 .and. cR <= nreal) then
        rhs_u(cR) = rhs_u(cR) + w_f * nx * uf
        rhs_v(cR) = rhs_v(cR) + w_f * ny * uf
      end if
    end do
    do i = 1, nreal
      if (z_vec(i) <= cell_min_z(i) + 1.0d-5) then
        uc(i) = 0.0d0
        vc(i) = 0.0d0
      else
        uc(i) = vel_invm(1, i) * rhs_u(i) + vel_invm(2, i) * rhs_v(i)
        vc(i) = vel_invm(2, i) * rhs_u(i) + vel_invm(3, i) * rhs_v(i)
      end if
    end do
  end subroutine reconstruct_2d_cell_vel

  subroutine compute_2d_vel_grad(nreal, ntot, nfaces, f_cells, is_internal, cell_xy, cell_min_z, z_vec, &
                                 uc, vc, grad_invm, grad_u, grad_v)
    !! Least-squares cell velocity gradient tensor (du/dx, du/dy) and (dv/dx, dv/dy) over wet internal pairs.
    integer, intent(in) :: nreal, ntot, nfaces
    integer(c_int32_t), intent(in) :: f_cells(2, nfaces)
    logical, intent(in) :: is_internal(nfaces)
    real(c_double), intent(in) :: cell_xy(2, ntot)
    real(real64), intent(in) :: cell_min_z(ntot), z_vec(ntot), uc(nreal), vc(nreal), grad_invm(3, nreal)
    real(real64), intent(out) :: grad_u(2, nreal), grad_v(2, nreal)
    real(real64) :: ru(2, nreal), rv(2, nreal), dxc, dyc, du, dv
    integer :: f, cL, cR, i

    ru = 0.0d0
    rv = 0.0d0
    do f = 1, nfaces
      if (.not. is_internal(f)) cycle
      cL = f_cells(1, f) + 1; cR = f_cells(2, f) + 1
      if (z_vec(cL) <= cell_min_z(cL) + 1.0d-4 .or. z_vec(cR) <= cell_min_z(cR) + 1.0d-4) cycle
      dxc = cell_xy(1, cR) - cell_xy(1, cL)
      dyc = cell_xy(2, cR) - cell_xy(2, cL)
      du  = uc(cR) - uc(cL)
      dv  = vc(cR) - vc(cL)
      ru(1, cL) = ru(1, cL) + dxc * du; ru(2, cL) = ru(2, cL) + dyc * du
      ru(1, cR) = ru(1, cR) + dxc * du; ru(2, cR) = ru(2, cR) + dyc * du
      rv(1, cL) = rv(1, cL) + dxc * dv; rv(2, cL) = rv(2, cL) + dyc * dv
      rv(1, cR) = rv(1, cR) + dxc * dv; rv(2, cR) = rv(2, cR) + dyc * dv
    end do
    do i = 1, nreal
      grad_u(1, i) = grad_invm(1, i) * ru(1, i) + grad_invm(2, i) * ru(2, i)
      grad_u(2, i) = grad_invm(2, i) * ru(1, i) + grad_invm(3, i) * ru(2, i)
      grad_v(1, i) = grad_invm(1, i) * rv(1, i) + grad_invm(2, i) * rv(2, i)
      grad_v(2, i) = grad_invm(2, i) * rv(1, i) + grad_invm(3, i) * rv(2, i)
    end do
  end subroutine compute_2d_vel_grad

  subroutine pcg_active_csr(nreal, n_act, act_list, ia, ja, diag_pos, a, b, x, &
       tol, max_iter, iters_used, rel_res, converged, diag_inv, r, z, p, v)
    !! Jacobi-preconditioned CG restricted to active rows (exact zero-cost equivalent of full-domain PCG
    !! when inactive rows have rhs=0 and zero off-diagonals).
    integer, intent(in) :: nreal, n_act, act_list(nreal), max_iter
    integer(int32), intent(in) :: ia(:), ja(:), diag_pos(:)
    real(real64), intent(in) :: a(:), b(nreal), tol
    real(real64), intent(inout) :: x(nreal)
    integer(c_int32_t), intent(out) :: iters_used
    real(real64), intent(out) :: rel_res
    logical, intent(out) :: converged
    real(real64), intent(inout) :: diag_inv(nreal), r(nreal), z(nreal), p(nreal), v(nreal)
    integer :: ka, i, k, itr
    real(real64) :: b_norm, r_norm, rho, rho_old, alpha, beta, denom, acc

    iters_used = 0_c_int32_t
    rel_res = 0.0d0
    converged = .true.
    if (n_act <= 0) return

    b_norm = 0.0d0
    do ka = 1, n_act
      i = act_list(ka)
      x(i) = 0.0d0
      diag_inv(i) = 1.0d0 / a(diag_pos(i))
      r(i) = b(i)
      b_norm = b_norm + b(i) * b(i)
    end do
    b_norm = sqrt(b_norm)
    if (b_norm <= 1.0d-30) return

    rho = 0.0d0
    do ka = 1, n_act
      i = act_list(ka)
      z(i) = diag_inv(i) * r(i)
      p(i) = z(i)
      rho = rho + r(i) * z(i)
    end do

    converged = .false.
    do itr = 1, max_iter
      iters_used = int(itr, c_int32_t)
      call win32_par_csr_spmv_dot(int(n_act, c_int32_t), act_list, ia, ja, a, p, v, denom)
      if (abs(denom) <= 1.0d-300) exit
      alpha = rho / denom
      call win32_par_pcg_axpy_norm(int(n_act, c_int32_t), act_list, alpha, p, v, x, r, r_norm)
      rel_res = sqrt(r_norm) / b_norm
      if (rel_res <= tol) then
        converged = .true.
        exit
      end if
      rho_old = rho
      if (abs(rho_old) <= 1.0d-300) exit
      call win32_par_pcg_z_dot(int(n_act, c_int32_t), act_list, diag_inv, r, z, rho)
      beta = rho / rho_old
      call win32_par_pcg_p_upd(int(n_act, c_int32_t), act_list, beta, z, p)
    end do
    ! Clear p on active entries so next call starts with clean zeros on inactive neighbors
    do ka = 1, n_act
      p(act_list(ka)) = 0.0d0
    end do
  end subroutine pcg_active_csr

  subroutine apply_plan_series(bc, series, valid)
    use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
    type(hydro_bc_t), intent(inout) :: bc
    real(real64), intent(in) :: series(:,:)
    logical, intent(out) :: valid
    integer :: n, k
    real(real32) :: step_days, first_day

    valid = .false.
    n = size(series,2)
    if (size(series,1) /= 2 .or. n == 0) return
    if (.not. all(ieee_is_finite(series))) return
    if (any(abs(series(1,:)) > huge(1.d0)/86400.d0)) return
    if (any(series(1,2:) < series(1,:n-1))) return
    valid = .true.

    ! Plan time is relative to the simulation start. Preserve the precision
    ! of an equivalent text series when the plan stores its float32 copy.
    if (bc%n_pts == n .and. allocated(bc%vals) .and. allocated(bc%t_sec)) then
      first_day = real(bc%t_sec(1)/86400.d0,real32)
      step_days = real(bc%dt_bc_sec/86400.d0,real32)
      do k = 1, n
        if (series(2,k) /= real(bc%vals(k),real32)) exit
        if (series(1,k) /= first_day + real(k-1,real32)*step_days .and. &
            series(1,k) /= real(bc%t_sec(k)/86400.d0,real32)) exit
      end do
      if (k > n) return
    end if
    bc%t_sec = series(1,:)*86400.d0
    bc%vals = series(2,:)
    bc%n_pts = n
  end subroutine apply_plan_series

  subroutine read_plan_boundary(fid, area_name, line_name, unique_name, bc, err_flag)
    use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
    integer(c_int32_t), intent(in) :: fid
    character(len=*), intent(in) :: area_name, line_name
    logical, intent(in) :: unique_name
    type(hydro_bc_t), intent(inout) :: bc
    integer, intent(out) :: err_flag
    character(len=*), parameter :: root = 'Event Conditions/Unsteady/Boundary Conditions/'
    character(len=256) :: path, prefix
    character(len=32) :: initial
    integer :: kind, rc, rank, rows, cols, k
    integer, parameter :: kinds(2) = [BC_2D_FLOW, BC_2D_STAGE]
    real(real64), allocatable :: series(:,:)
    real(real64) :: slope
    logical :: valid

    err_flag = 0
    if (len_trim(line_name) == 0) return
    do k = 1, size(kinds)
      kind = kinds(k)
      if (kind == BC_2D_FLOW) then
        prefix = root//'Flow Hydrographs/'
      else
        prefix = root//'Stage Hydrographs/'
      end if
      path = trim(prefix)//'SA: '//trim(area_name)//' BCLine: '//trim(line_name)
      if (.not. h5_path_exists(fid,path)) then
        if (.not. unique_name) cycle
        path = trim(prefix)//'BCLine: '//trim(line_name)
        if (.not. h5_path_exists(fid,path)) cycle
      end if
      rc = h5_dims(fid,path,rank,rows,cols)
      if (rc /= 0 .or. rank /= 2 .or. rows <= 0 .or. cols /= 2 .or. rows > huge(rows)/2) goto 900
      allocate(series(2,rows),stat=rc)
      if (rc /= 0) goto 900
      rc = h5_read_f64(fid,path,series,size(series))
      if (rc /= size(series)) goto 900
      if (bc%kind /= kind) bc = hydro_bc_t(kind=kind,area2d=area_name,bcline=line_name)
      call apply_plan_series(bc,series,valid)
      if (.not. valid) goto 900
      if (kind == BC_2D_FLOW) then
        rc = h5_attr_f64(fid,path,'EG Slope For Distributing Flow',slope)
        if (rc == 0) then
          if (.not. ieee_is_finite(slope)) goto 900
          if (slope /= real(bc%slope,real32)) bc%slope = slope
        end if
      else
        rc = h5_attr_str(fid,path,'Use Initial Stage',initial)
        if (rc == 0) bc%use_init_stage = str_ieq(initial,'True') .or. str_ieq(initial,'T') .or. &
                                         trim(initial) == '1' .or. trim(initial) == '-1'
      end if
      return
    end do
    return
900 err_flag = -4
    write(*,'(A)') 'INVALID_2D_HYDROGRAPH='//trim(line_name)
  end subroutine read_plan_boundary

#ifdef RAS_WITH_SEDIMENT
  subroutine run_fv2d(fid, params, bcs, nbc, ic_path, bco_path, err_flag, sed_cfg)
#else
  subroutine run_fv2d(fid, params, bcs, nbc, ic_path, bco_path, err_flag)
#endif
    integer(c_int32_t), intent(in) :: fid
    type(sim_params_t), intent(in) :: params
    type(hydro_bc_t), intent(in) :: bcs(MAX_BC)
    integer, intent(in) :: nbc
    character(len=*), intent(in) :: ic_path, bco_path
    integer, intent(out) :: err_flag
#ifdef RAS_WITH_SEDIMENT
    type(sed_sim_cfg_t), intent(in) :: sed_cfg

    type(sed_2d_state_t) :: sed2d
    real(real64), allocatable :: dz_bed_cell(:), cell_vol(:), cell_area_wet(:), cell_eff_minz(:)
    real(real64), allocatable :: bc_line_q(:)
    real(real64), allocatable :: sed_flow(:), sed_area(:), sed_bc_flow(:), bed_volume_change(:)
    real(real64) :: sed_dt, sed_period, warm_seconds(3), warm_dt(3)
    integer :: sed_steps, warm_count(3), warm_start(3), phase
    integer, allocatable :: f_cells_1b(:, :)
    real(real64) :: dz_face_bed
#endif

    integer(c_int32_t) :: ndims, d0, d1, rc, iters_used
    integer :: n2d, nbc_lines, nef, i, j, k, f, cL, cR, ntot_cells, nreal, nfaces, m_ve, m_fe
    integer :: step, n_steps, out_stride, n_out, out_idx, outer_it, iu_bco, iu_ic, ios_bco, ios_ic, ia_idx, ib_l, bi_it, n_bc_f
    integer :: n_ic, precip_idx, ic_c, c_p, n_act, ka, bf_k, bf_end, tw_h5, n_ext_bc
    integer(c_int32_t) :: n_h5_p
    real(real64) :: dt, t_curr, phi_u, g, t_start_cpu, t_end_cpu
    real(real64) :: base_dt, duration_sec, output_dt, requested_interval, saved_dt
    real(real64) :: rain_fts, q_inl_c, dq_inl_dz, h5_pt(2048), h5_pv(2048)
    type(hydro_bc_t) :: h5_precip_bc
    type(internal_gate_t), allocatable :: gates(:)
    integer :: gate_count, gate_idx
    real(real64) :: zf, area_f, wp_f, mann_f, r_f, k_f, d_lr, dh, fric_f, cf, q_f, v_c, a_w
    real(real64) :: vol_start, vol_end, flux_in, flux_out, err_vol, err_pct, max_ws_err, vol_cur, vol_err_step, volume_residual
    real(real64) :: total_start, total_end, total_in, total_out, area_max_err, bed_displacement, total_displacement
    real(real64) :: ic_hours, ramp_fraction, ramp_steps, ws_tol, volume_tol, theta_run, theta_warm
    real(real64) :: mixing_long, mixing_trans, mixing_normal, smag_coeff, mixing_depth, filter_width
    real(real64) :: bed_offset, volume_before, volume_after, storage_slope, storage_error
    integer :: mesh_idx, equation, max_outer, turbulence, linear_iterations
    character(len=*), parameter :: plan_group = 'Plan Data/Plan Parameters'
    character(len=64) :: mesh_setting
    real(real64) :: rel_res, q_target_bc, w_sum, max_vel_step, max_ws_step, min_ws_step, z_new, z_dry_eps
    real(real64) :: z_lo_bc, z_hi_bc, z_mid_bc, s0_bc, k_bc, ramp_w, len_sum, max_rhs_abs
    real(real64) :: dxc, dyc, det_m, m11, m12, m22, dz_dn, dz_dt, grad_mag, gx_f, gy_f, z_dn_eff
    real(real64) :: theta_2d, f_cor, nx_f, ny_f, w_n, v_mag_f, u_star_f, nu_t_f, u_tmp
    integer :: nvertices
    integer(int32), allocatable :: tangent_faces(:,:,:)
    real(real64), allocatable :: tangent_weights(:,:,:), vertex_weight(:), z_half(:)
    integer(int32), allocatable :: cell_info(:,:), cell_faces(:,:), ends(:,:)
    real(real64), allocatable :: xy(:,:), face_vel(:,:), vertex_vel(:,:)
    real(real64), allocatable :: path_nodes(:,:), node_inverse(:,:), polygon_area(:), face_offset(:,:)
    real(real64), allocatable :: advected_face(:,:), advected_node(:,:), cell_depth(:)
    real(real64) :: mixing_area, weight_left, weight_right, strain_u(2), strain_v(2)
    logical :: mesh_loaded, trace_mesh
    real(real64) :: coverage_sum
    logical :: converged, any_wet_bc, check_storage, gate_flow_active

    character(len=16), allocatable :: a2d_names(:)
    real(c_float), allocatable :: a2d_mann(:)
    integer(c_int32_t), allocatable :: a2d_cnt(:)

    character(len=32), allocatable :: bcl_names(:)
    character(len=16), allocatable :: bcl_sa2d(:)
    character(len=8),  allocatable :: bcl_type(:)
    integer(c_int32_t), allocatable :: ef_bcid(:), ef_fidx(:)

    real(c_double), allocatable :: cell_xy(:, :)
    real(c_float),  allocatable :: cell_min_z_f32(:), cell_surf_f32(:), cell_mann_f32(:), ve_vals_f32(:, :)
    real(c_float),  allocatable :: fa_vals_f32(:, :), f_nlen_f32(:, :), f_minz_f32(:)
    integer(c_int32_t), allocatable :: ve_info(:, :), fa_info(:, :), f_cells(:, :)

    real(real64), allocatable :: cell_min_z(:), cell_surf(:), cell_mann(:), ve_vals(:, :)
    real(real64), allocatable :: fa_vals(:, :), f_nlen(:, :), f_minz(:), f_dist(:)
    logical, allocatable :: is_internal(:), bcl_use_tw_dist(:), bcl_has_face_frac(:), act_flag(:)
    integer(c_int32_t), allocatable :: is_internal_i32(:), face_act_buf(:), act_flag_i32(:)
    real(real64), allocatable :: face_cf_buf(:), face_qf_buf(:), f_area_wet(:), face_crest(:), normal_slope(:)
    real(real64) :: dummy_dbl(1)
    integer(c_int32_t) :: non_newt_i32
    type(hydro_bc_t), allocatable :: line_bc(:)
    integer, allocatable :: face_bc_line(:), slot_LR(:), slot_RL(:)
    integer, allocatable :: bcl_f_start(:), bcl_f_cnt(:), bcl_f_idx(:), act_list(:)
    real(real64), allocatable :: last_normal_stage(:), bc_fraction(:), bc_face_q(:), bc_flow_area(:)
    real(real64), allocatable :: grad_invm(:, :), grad_rhs(:, :), grad_z(:, :)
    real(real64), allocatable :: vel_invm(:, :), cell_uc(:), cell_vc(:), grad_u(:, :), grad_v(:, :), visc_acc(:, :)
    real(real64), allocatable :: u_elm_rhs(:), u_face_t(:), u_face_iter(:)

    real(real64), allocatable :: z_curr(:), z_prev(:), z_iter(:), vol_prev(:), u_face(:), q_face(:)
    real(c_float), allocatable :: ws_max(:,:), ws_min(:,:), fv_max(:,:), fv_min(:,:), cell_max_err(:,:)
    real(c_float) :: days, stage, velocity
    real(c_float), allocatable :: last_correction(:)
    integer(c_int32_t), allocatable :: cell_last_it(:), cell_cum_it(:)

    integer(int32), allocatable :: csr_ia(:), csr_ja(:), csr_diag(:)
    real(real64), allocatable :: csr_a(:), rhs(:), dz_vec(:)
    real(real64), allocatable :: pcg_dinv(:), pcg_r(:), pcg_z(:), pcg_p(:), pcg_v(:)

    real(c_double), allocatable :: out_time(:)
    real(c_float),  allocatable :: out_dt(:), out_ws(:, :), out_fv(:, :)
    real(c_float),  allocatable :: comp_outer(:, :), comp_inner(:, :), comp_tot(:, :), comp_vol(:, :)
    real(c_float),  allocatable :: comp_verr(:, :), comp_maxv(:, :), comp_maxw(:, :), comp_minw(:, :)
    real(c_float),  allocatable :: comp_pct(:, :), comp_dt(:, :), comp_maxres(:, :), comp_maxcorr(:, :)
    character(len=19), allocatable :: out_ts19(:)
    character(len=22), allocatable :: out_ts22(:)
    character(len=64), allocatable :: a2d_names64(:)
    character(len=256) :: p2d

    err_flag = 0
    call cpu_time(t_start_cpu)
    g = params%g_acc

    rc = h5_dims(fid, 'Geometry/2D Flow Areas/Attributes', ndims, d0, d1)
    if (rc /= 0 .or. d0 <= 0) then
      err_flag = -1; return
    end if
    n2d = d0
    allocate(a2d_names(n2d), a2d_mann(n2d), a2d_cnt(n2d), a2d_names64(n2d))
    rc = un_h5_read_2d_area_attrs(fid, n2d, a2d_names, a2d_mann, a2d_cnt)
    do i = 1, n2d; a2d_names64(i) = a2d_names(i); end do

    ! Read Boundary Condition Lines
    nbc_lines = 0; nef = 0
    rc = h5_dims(fid, 'Geometry/Boundary Condition Lines/Attributes', ndims, d0, d1)
    if (rc == 0 .and. d0 > 0) then
      nbc_lines = d0
      allocate(bcl_names(nbc_lines), bcl_sa2d(nbc_lines), bcl_type(nbc_lines), line_bc(nbc_lines))
      rc = un_h5_read_bc_lines(fid, nbc_lines, bcl_names, bcl_sa2d, bcl_type)
      if (rc /= 0) then
        err_flag = -4
        return
      end if
      do i = 1, nbc_lines
        do j = 1, nbc
          if (any(bcs(j)%kind == [BC_2D_FLOW,BC_2D_STAGE,BC_2D_NORMAL]) .and. &
              trim(adjustl(bcs(j)%bcline)) == trim(adjustl(bcl_names(i)))) then
            if (len_trim(bcl_sa2d(i)) > 0 .and. len_trim(bcs(j)%area2d) > 0) then
              if (trim(adjustl(bcs(j)%area2d)) /= trim(adjustl(bcl_sa2d(i)))) cycle
            end if
            line_bc(i) = bcs(j)
            exit
          end if
        end do
        call read_plan_boundary(fid,trim(adjustl(bcl_sa2d(i))),trim(adjustl(bcl_names(i))), &
                                count(bcl_names == bcl_names(i)) == 1,line_bc(i),err_flag)
        if (err_flag /= 0) return
      end do
    else
      allocate(bcl_names(0), bcl_sa2d(0), bcl_type(0), line_bc(0))
    end if

    rc = h5_dims(fid, 'Geometry/Boundary Condition Lines/External Faces', ndims, d0, d1)
    if (rc == 0 .and. d0 > 0) then
      nef = d0
      allocate(ef_bcid(nef), ef_fidx(nef))
      rc = un_h5_read_ext_faces(fid, nef, ef_bcid, ef_fidx)
    else
      allocate(ef_bcid(1), ef_fidx(1))
    end if

    ! Ensure Results/Unsteady output groups & write root/time datasets
    rc = h5_ensure_grp(fid, 'Results/Unsteady/Summary')
    rc = h5_ensure_grp(fid, 'Results/Unsteady/Geometry Info')
    rc = h5_ensure_grp(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/2D Flow Areas')
    rc = h5_ensure_grp(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Summary Output/2D Flow Areas')

    base_dt = max(0.05d0, params%dt_sec)
    dt = base_dt
#ifdef RAS_WITH_SEDIMENT
    requested_interval = params%map_dt_sec
#else
    ! A finer mapping interval requests additional HDF frames without
    ! requiring a subsecond DSS hydrograph interval.
    requested_interval = params%out_dt_sec
    if (params%map_dt_sec > 0.d0) requested_interval = min(requested_interval, params%map_dt_sec)
#endif
    call output_grid(params%total_sec, requested_interval, base_dt, duration_sec, output_dt, out_stride, n_steps, n_out)
    allocate(out_time(n_out), out_dt(n_out), out_ts19(n_out), out_ts22(n_out))
    t_curr = 0.0d0
    saved_dt = base_dt
    do j = 1, n_out
      if (j > 1) call integration_step(min((j-1)*out_stride, n_steps), out_stride, base_dt, &
                                      duration_sec, output_dt, t_curr, saved_dt)
      out_time(j) = t_curr / 86400.0d0
      out_dt(j) = real(saved_dt, c_float)
      call format_ras_timestamp(params%start_jdn + out_time(j), out_ts19(j), out_ts22(j))
    end do

    rc = h5_write_f64_1d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Time', n_out, out_time)
    rc = h5_write_f32_1d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Time Step', n_out, out_dt)
    rc = h5_write_str_1d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Time Date Stamp', n_out, 19, out_ts19)
    rc = h5_write_str_1d(fid, 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Time Date Stamp (ms)', n_out, 22, out_ts22)
    rc = h5_write_str_1d(fid, 'Results/Unsteady/Geometry Info/2D Area(s)', n2d, 64, a2d_names64)

    open(newunit=iu_bco, file=trim(bco_path), status='replace', action='write', iostat=ios_bco)
    if (ios_bco == 0) then
      write(iu_bco, '(A)') '  RiverWorkbench 2D Unsteady Flow Simulation'
      write(iu_bco, '(A,A)') '  Project: ', trim(params%proj_title)
      write(iu_bco, '(A,A)') '  Plan   : ', trim(params%plan_title)
    end if

    total_start = 0.0d0; total_end = 0.0d0; total_in = 0.0d0; total_out = 0.0d0
    total_displacement = 0.0d0
    max_ws_err = 0.0d0
    call init_pipe_2d_coupling(fid, n_steps, base_dt, output_dt)

    ! Solve each 2D Flow Area
    do ia_idx = 1, n2d
      dt = base_dt
      vol_start = 0.0d0; vol_end = 0.0d0; flux_in = 0.0d0; flux_out = 0.0d0
      bed_displacement = 0.0d0
      area_max_err = 0.0d0
      mesh_idx = ia_idx
      do j = 1, n2d
        rc = h5_attr_str(fid, plan_group, '2D Names', mesh_setting, j)
        if (rc /= 0) exit
        if (str_ieq(mesh_setting, a2d_names(ia_idx))) then
          mesh_idx = j
          exit
        end if
      end do
      equation = params%eq_set_2d
      rc = h5_attr_str(fid, plan_group, '2D Equation Set', mesh_setting, mesh_idx)
      if (rc == 0) then
        call str_upper(mesh_setting)
        select case (trim(mesh_setting))
        case ('DIFFUSION WAVE', 'DWE')
          equation = 0
        case ('SWE-ELM')
          equation = 1
        case ('SWE-EM')
          equation = 2
        end select
      end if
      phi_u = merge(1.0d0, 1.4859d0, params%is_si)
      if (equation == 0 .and. .not. params%is_si) phi_u = 0.3048d0**(-1.d0/3.d0)
      turbulence = params%turb_form_2d
      rc = h5_attr_str(fid, plan_group, '2D Turbulence Formulation', mesh_setting, mesh_idx)
      if (rc == 0) then
        call str_upper(mesh_setting)
        select case (trim(mesh_setting))
        case ('NONE')
          turbulence = 0
        case ('NON-CONSERVATIVE', 'NONCONSERVATIVE')
          turbulence = 1
        case ('CONSERVATIVE')
          turbulence = 2
        end select
      end if
      ic_hours = params%ic_time_2d_hr
#ifdef RAS_WITH_SEDIMENT
      ic_hours = max(ic_hours, params%ic_time_2d_pfile_hr)
#endif
      ic_hours = mesh_parameter('2D Initial Conditions Ramp Up Time (hrs)', ic_hours)
      ramp_fraction = mesh_parameter('2D Boundary Condition Ramp Up Fraction', params%ramp_frac_2d)
      max_outer = nint(mesh_parameter('2D Maximum Iterations', dble(params%max_iter_2d)))
      ws_tol = mesh_parameter('2D Water Surface Tolerance', params%ws_tol_2d)
      volume_tol = mesh_parameter('2D Volume Tolerance', params%vol_tol_2d)
      theta_run = mesh_parameter('2D Theta', params%theta_2d)
      theta_warm = mesh_parameter('2D Theta Warmup', theta_run)
      mixing_long = mesh_parameter('2D Longitudinal Mixing Coefficient', params%eddy_long_2d)
      mixing_trans = mesh_parameter('2D Transverse Mixing Coefficient', params%eddy_trans_2d)
      smag_coeff = mesh_parameter('2D Smagorinsky Mixing Coefficient', params%smag_c_2d)
      precip_idx = 0
      h5_precip_bc%n_pts = 0
      if (allocated(h5_precip_bc%t_sec)) deallocate(h5_precip_bc%t_sec)
      if (allocated(h5_precip_bc%vals)) deallocate(h5_precip_bc%vals)
      do j = 1, nbc
        if (bcs(j)%kind == BC_PRECIP .and. bcs(j)%n_pts > 0) then
          if (trim(adjustl(bcs(j)%area2d)) == trim(adjustl(a2d_names(ia_idx))) .or. &
              (len_trim(bcs(j)%area2d) == 0 .and. precip_idx == 0)) then
            precip_idx = j
            if (len_trim(bcs(j)%area2d) > 0) exit
          end if
        end if
      end do
      if (precip_idx == 0) then
        n_h5_p = 0
        rc = un_h5_read_precip_2d(fid, trim(adjustl(a2d_names(ia_idx))), &
             int(len_trim(adjustl(a2d_names(ia_idx))), c_int32_t), 2048_c_int32_t, n_h5_p, h5_pt, h5_pv)
        if (rc == 0 .and. n_h5_p > 0) then
          h5_precip_bc%n_pts = int(n_h5_p)
          allocate(h5_precip_bc%t_sec(n_h5_p), h5_precip_bc%vals(n_h5_p))
          h5_precip_bc%t_sec = h5_pt(1:n_h5_p)
          h5_precip_bc%vals  = h5_pv(1:n_h5_p)
        end if
      end if
      p2d = 'Geometry/2D Flow Areas/'//trim(adjustl(a2d_names(ia_idx)))

      rc = h5_dims(fid, trim(p2d)//'/Cells Minimum Elevation', ndims, d0, d1)
      if (rc /= 0 .or. d0 <= 0) cycle
      ntot_cells = d0
      nreal = a2d_cnt(ia_idx)
      if (nreal <= 0 .or. nreal > ntot_cells) nreal = ntot_cells

      rc = h5_dims(fid, trim(p2d)//'/Faces Cell Indexes', ndims, d0, d1)
      if (rc /= 0 .or. d0 <= 0) cycle
      nfaces = d0

      allocate(cell_xy(2, ntot_cells), cell_min_z_f32(ntot_cells), cell_surf_f32(ntot_cells), cell_mann_f32(ntot_cells))
      allocate(cell_min_z(ntot_cells), cell_surf(ntot_cells), cell_mann(ntot_cells))
      allocate(ve_info(2, ntot_cells), f_cells(2, nfaces), fa_info(2, nfaces), f_nlen_f32(3, nfaces), f_minz_f32(nfaces))
      allocate(f_area_wet(nfaces), z_half(ntot_cells))
      allocate(f_nlen(3, nfaces), f_minz(nfaces), f_dist(nfaces), is_internal(nfaces), face_bc_line(nfaces))
      allocate(is_internal_i32(nfaces), face_cf_buf(nfaces), face_qf_buf(nfaces), face_act_buf(nfaces), act_flag_i32(max(1, nreal)))
      dummy_dbl(1) = 0.0d0
      non_newt_i32 = merge(1_c_int32_t, 0_c_int32_t, params%non_newt_method > 0 .or. params%lava_active > 0)

      rc = h5_read_f64(fid, trim(p2d)//'/Cells Center Coordinate', cell_xy, 2*ntot_cells)
      rc = h5_read_f32(fid, trim(p2d)//'/Cells Minimum Elevation', cell_min_z_f32, ntot_cells)
      rc = h5_read_f32(fid, trim(p2d)//'/Cells Surface Area', cell_surf_f32, ntot_cells)
      rc = h5_read_f32(fid, trim(p2d)//"/Cells Center Manning's n", cell_mann_f32, ntot_cells)
      rc = h5_read_i32(fid, trim(p2d)//'/Cells Volume Elevation Info', ve_info, 2*ntot_cells)

      rc = h5_dims(fid, trim(p2d)//'/Cells Volume Elevation Values', ndims, d0, d1)
      m_ve = max(1, d0)
      allocate(ve_vals_f32(2, m_ve), ve_vals(2, m_ve))
      if (rc == 0 .and. d0 > 0) rc = h5_read_f32(fid, trim(p2d)//'/Cells Volume Elevation Values', ve_vals_f32, 2*m_ve)
      ve_vals = dble(ve_vals_f32)
      deallocate(ve_vals_f32)

      rc = h5_read_i32(fid, trim(p2d)//'/Faces Cell Indexes', f_cells, 2*nfaces)
      rc = h5_read_i32(fid, trim(p2d)//'/Faces Area Elevation Info', fa_info, 2*nfaces)
      rc = h5_read_f32(fid, trim(p2d)//'/Faces NormalUnitVector and Length', f_nlen_f32, 3*nfaces)
      rc = h5_read_f32(fid, trim(p2d)//'/Faces Minimum Elevation', f_minz_f32, nfaces)

      rc = h5_dims(fid, trim(p2d)//'/Faces Area Elevation Values', ndims, d0, d1)
      m_fe = max(1, d0)
      allocate(fa_vals_f32(4, m_fe), fa_vals(4, m_fe))
      if (rc == 0 .and. d0 > 0) rc = h5_read_f32(fid, trim(p2d)//'/Faces Area Elevation Values', fa_vals_f32, 4*m_fe)
      fa_vals = dble(fa_vals_f32)
      deallocate(fa_vals_f32)

      cell_min_z = dble(cell_min_z_f32); cell_surf = max(1.0d-6, dble(cell_surf_f32))
      cell_mann  = max(0.005d0, dble(cell_mann_f32))
      f_nlen = dble(f_nlen_f32); f_minz = dble(f_minz_f32)
      deallocate(cell_min_z_f32, cell_surf_f32, cell_mann_f32, f_nlen_f32, f_minz_f32)

      do i = 1, ntot_cells
        if (cell_min_z(i) /= cell_min_z(i)) cell_min_z(i) = 0.0d0
        if (cell_surf(i) /= cell_surf(i) .or. cell_surf(i) <= 0.0d0) cell_surf(i) = 1.0d0
        if (cell_mann(i) /= cell_mann(i) .or. cell_mann(i) < 0.005d0) cell_mann(i) = max(0.005d0, dble(a2d_mann(ia_idx)))
      end do
      do f = 1, nfaces
        if (f_minz(f) /= f_minz(f)) f_minz(f) = 0.0d0
        cL = f_cells(1, f) + 1; cR = f_cells(2, f) + 1
        if (cL >= 1 .and. cL <= nreal .and. cR > nreal .and. cR <= ntot_cells) cell_min_z(cR) = f_minz(f)
        if (cR >= 1 .and. cR <= nreal .and. cL > nreal .and. cL <= ntot_cells) cell_min_z(cL) = f_minz(f)
        is_internal(f) = (cL >= 1 .and. cL <= nreal .and. cR >= 1 .and. cR <= nreal)
        is_internal_i32(f) = merge(1_c_int32_t, 0_c_int32_t, is_internal(f))
        if (cL >= 1 .and. cL <= ntot_cells .and. cR >= 1 .and. cR <= ntot_cells) then
          if (f_nlen(1, f)*f_nlen(1, f) + f_nlen(2, f)*f_nlen(2, f) > 0.5d0) then
            f_dist(f) = max(0.25d0 * max(1.0d-3, f_nlen(3, f)), &
                        abs(f_nlen(1, f) * (cell_xy(1, cR) - cell_xy(1, cL)) + &
                            f_nlen(2, f) * (cell_xy(2, cR) - cell_xy(2, cL))))
          else
            f_dist(f) = max(0.25d0 * max(1.0d-3, f_nlen(3, f)), &
                        hypot(cell_xy(1, cR) - cell_xy(1, cL), cell_xy(2, cR) - cell_xy(2, cL)))
          end if
        else
          f_dist(f) = max(1.0d-2, f_nlen(3, f))
        end if
      end do

      mesh_loaded = .false.
      if (equation == 0 .or. equation == 1 .or. any(bcs(1:nbc)%kind == BC_GATE_TS)) call load_mesh()
      trace_mesh = mesh_loaded .and. equation == 1
      if (mesh_loaded .and. (equation == 0 .or. trace_mesh)) call prepare_face_geometry()
      gate_count = 0
      if (any(bcs(1:nbc)%kind == BC_GATE_TS)) then
        call load_internal_gates()
        if (err_flag /= 0) then
          if (ios_bco == 0) close(iu_bco)
          return
        end if
      end if

      allocate(grad_invm(3, max(1, nreal)))
      if (equation == 0) then
        allocate(normal_slope(nfaces))
        if (.not. mesh_loaded) allocate(face_crest(nfaces), grad_rhs(2, nreal), grad_z(2, nreal))
      end if
      allocate(vel_invm(3, max(1, nreal)), cell_uc(max(1, nreal)), cell_vc(max(1, nreal)))
      allocate(grad_u(2, max(1, nreal)), grad_v(2, max(1, nreal)), visc_acc(2, max(1, nreal)))
      allocate(u_elm_rhs(nfaces), u_face_t(nfaces), u_face_iter(nfaces), cell_depth(nreal))
      grad_invm = 0.0d0
      vel_invm = 0.0d0
      cell_uc = 0.0d0; cell_vc = 0.0d0; grad_u = 0.0d0; grad_v = 0.0d0; visc_acc = 0.0d0
      u_elm_rhs = 0.0d0; u_face_t = 0.0d0; u_face_iter = 0.0d0
      do f = 1, nfaces
        cL = f_cells(1, f) + 1; cR = f_cells(2, f) + 1
        nx_f = f_nlen(1, f); ny_f = f_nlen(2, f); w_n = max(1.0d-3, f_nlen(3, f))
        if (cL >= 1 .and. cL <= nreal) then
          vel_invm(1, cL) = vel_invm(1, cL) + w_n * nx_f * nx_f
          vel_invm(2, cL) = vel_invm(2, cL) + w_n * nx_f * ny_f
          vel_invm(3, cL) = vel_invm(3, cL) + w_n * ny_f * ny_f
        end if
        if (cR >= 1 .and. cR <= nreal) then
          vel_invm(1, cR) = vel_invm(1, cR) + w_n * nx_f * nx_f
          vel_invm(2, cR) = vel_invm(2, cR) + w_n * nx_f * ny_f
          vel_invm(3, cR) = vel_invm(3, cR) + w_n * ny_f * ny_f
        end if
        if (.not. is_internal(f)) cycle
        dxc = cell_xy(1, cR) - cell_xy(1, cL)
        dyc = cell_xy(2, cR) - cell_xy(2, cL)
        if (equation == 0) then
          w_n = 1.0d0 / max(1.0d-12, hypot(dxc,dyc))
          dxc = dxc * w_n
          dyc = dyc * w_n
        end if
        grad_invm(1, cL) = grad_invm(1, cL) + dxc * dxc
        grad_invm(2, cL) = grad_invm(2, cL) + dxc * dyc
        grad_invm(3, cL) = grad_invm(3, cL) + dyc * dyc
        grad_invm(1, cR) = grad_invm(1, cR) + dxc * dxc
        grad_invm(2, cR) = grad_invm(2, cR) + dxc * dyc
        grad_invm(3, cR) = grad_invm(3, cR) + dyc * dyc
      end do
      do i = 1, nreal
        m11 = vel_invm(1, i); m12 = vel_invm(2, i); m22 = vel_invm(3, i)
        det_m = m11 * m22 - m12 * m12
        if (det_m > 1.0d-12 * (m11 + m22) * (m11 + m22) .and. det_m > 1.0d-12) then
          vel_invm(1, i) =  m22 / det_m
          vel_invm(2, i) = -m12 / det_m
          vel_invm(3, i) =  m11 / det_m
        else
          vel_invm(:, i) = 0.0d0
        end if
      end do
      if (params%coriolis_2d /= 0) then
        f_cor = 2.0d0 * 7.2921159d-5 * sin(params%lat_deg_2d * 3.141592653589793d0 / 180.0d0)
      else
        f_cor = 0.0d0
      end if

      face_bc_line = 0
      allocate(last_normal_stage(nbc_lines))
      last_normal_stage = -huge(1.0d0)
      allocate(bc_fraction(nfaces), bcl_use_tw_dist(max(1, nbc_lines)), &
               bcl_has_face_frac(max(1, nbc_lines)), bc_face_q(nfaces), bc_flow_area(nfaces))
      allocate(bcl_f_start(max(1, nbc_lines)), bcl_f_cnt(max(1, nbc_lines)))
      bc_fraction = 1.0d0; bcl_use_tw_dist = .true.; bcl_has_face_frac = .false.; bc_face_q = 0.0d0
      bcl_f_start = 1; bcl_f_cnt = 0
#ifdef RAS_WITH_SEDIMENT
      allocate(bc_line_q(max(1, nbc_lines)))
      bc_line_q = 0.0d0
#endif
      n_ext_bc = 0
      do i = 1, nef
        f = ef_fidx(i) + 1
        j = ef_bcid(i) + 1
        if (f >= 1 .and. f <= nfaces .and. j >= 1 .and. j <= nbc_lines) then
          if (len_trim(bcl_sa2d(j)) > 0 .and. &
              trim(adjustl(bcl_sa2d(j))) /= trim(adjustl(a2d_names(ia_idx)))) cycle
          face_bc_line(f) = j
          bcl_f_cnt(j) = bcl_f_cnt(j) + 1
          n_ext_bc = n_ext_bc + 1
        end if
      end do
      do ib_l = 1, nbc_lines
        bcl_use_tw_dist(ib_l) = line_bc(ib_l)%tw_check
        if (bcl_f_cnt(ib_l) <= 0) cycle
        call read_flow_coverage(ib_l, bcl_f_cnt(ib_l))
        tw_h5 = un_h5_get_2d_flow_tw_check(fid, trim(adjustl(a2d_names(ia_idx))), &
             int(len_trim(adjustl(a2d_names(ia_idx))), c_int32_t), trim(adjustl(bcl_names(ib_l))), &
             int(len_trim(adjustl(bcl_names(ib_l))), c_int32_t))
        if (tw_h5 >= 0) then
          bcl_use_tw_dist(ib_l) = (tw_h5 > 0)
        else if (bcl_has_face_frac(ib_l)) then
          bcl_use_tw_dist(ib_l) = .true.
        end if
      end do
      allocate(bcl_f_idx(max(1, n_ext_bc)))
      bcl_f_idx = 0
      k = 1
      do ib_l = 1, nbc_lines
        bcl_f_start(ib_l) = k
        k = k + bcl_f_cnt(ib_l)
        bcl_f_cnt(ib_l) = 0
      end do
      do f = 1, nfaces
        j = face_bc_line(f)
        if (j >= 1 .and. j <= nbc_lines) then
          bcl_f_idx(bcl_f_start(j) + bcl_f_cnt(j)) = f
          bcl_f_cnt(j) = bcl_f_cnt(j) + 1
        end if
      end do

      ! Include the unit normal in the DWE gradient fit. Only prescribed
      ! wet stages contribute a nonzero exterior slope to the right hand side.
      do f = 1, nfaces
        if (is_internal(f)) cycle
        if (equation /= 0 .and. face_bc_line(f) > 0) cycle
        cL = f_cells(1, f) + 1; cR = f_cells(2, f) + 1
        if (cL >= 1 .and. cL <= ntot_cells .and. cR >= 1 .and. cR <= ntot_cells) then
          dxc = cell_xy(1, cR) - cell_xy(1, cL)
          dyc = cell_xy(2, cR) - cell_xy(2, cL)
          if (equation == 0) then
            dxc = f_nlen(1,f)
            dyc = f_nlen(2,f)
          end if
          if (cL <= nreal) then
            grad_invm(1, cL) = grad_invm(1, cL) + dxc * dxc
            grad_invm(2, cL) = grad_invm(2, cL) + dxc * dyc
            grad_invm(3, cL) = grad_invm(3, cL) + dyc * dyc
          end if
          if (cR <= nreal) then
            grad_invm(1, cR) = grad_invm(1, cR) + dxc * dxc
            grad_invm(2, cR) = grad_invm(2, cR) + dxc * dyc
            grad_invm(3, cR) = grad_invm(3, cR) + dyc * dyc
          end if
        end if
      end do
      do i = 1, nreal
        m11 = grad_invm(1, i); m12 = grad_invm(2, i); m22 = grad_invm(3, i)
        det_m = m11 * m22 - m12 * m12
        if (det_m > 1.0d-12 * (m11 + m22) * (m11 + m22) .and. det_m > 1.0d-12) then
          grad_invm(1, i) =  m22 / det_m
          grad_invm(2, i) = -m12 / det_m
          grad_invm(3, i) =  m11 / det_m
        else
          grad_invm(:, i) = 0.0d0
        end if
      end do

      ! Build CSR matrix once
      allocate(slot_LR(nfaces), slot_RL(nfaces))
      call build_2d_csr(nreal, nfaces, f_cells, is_internal, csr_ia, csr_ja, csr_diag, slot_LR, slot_RL)
      allocate(csr_a(size(csr_ja)), rhs(nreal), dz_vec(nreal))
      allocate(act_flag(nreal), act_list(nreal))
      allocate(pcg_dinv(nreal), pcg_r(nreal), pcg_z(nreal), pcg_p(nreal), pcg_v(nreal))
      pcg_p = 0.0d0

      allocate(z_curr(ntot_cells), z_prev(ntot_cells), z_iter(ntot_cells), vol_prev(nreal))
      allocate(u_face(nfaces), q_face(nfaces))
      allocate(ws_max(ntot_cells,2), ws_min(ntot_cells,2), fv_max(nfaces,2), fv_min(nfaces,2))
      allocate(cell_max_err(ntot_cells,2), cell_last_it(ntot_cells), cell_cum_it(ntot_cells), last_correction(nreal))
#ifdef RAS_WITH_SEDIMENT
      allocate(dz_bed_cell(ntot_cells), cell_vol(ntot_cells), cell_area_wet(ntot_cells), cell_eff_minz(ntot_cells))
      allocate(f_cells_1b(2, nfaces))
      dz_bed_cell = 0.0d0; cell_vol = 0.0d0; cell_area_wet = 0.0d0; f_area_wet = 0.0d0
      cell_eff_minz = cell_min_z
      do f = 1, nfaces
        f_cells_1b(1, f) = f_cells(1, f) + 1
        f_cells_1b(2, f) = f_cells(2, f) + 1
      end do
#endif

      z_curr = cell_min_z
      do j = 1, params%n_init_sa
        if (trim(adjustl(a2d_names(ia_idx))) == trim(adjustl(params%init_sa_name(j)))) then
          do i = 1, ntot_cells
            z_curr(i) = max(cell_min_z(i), params%init_sa_z(j))
          end do
          exit
        end if
      end do
      ! Before matrix assembly, use the CSR entries for the lowest connecting
      ! sill of each pair. Multiple faces may share one off-diagonal entry.
      if (any(bcl_f_cnt > 0)) then
        csr_a = huge(1.d0)
        do f = 1, nfaces
          if (slot_LR(f) == 0) cycle
          csr_a(slot_LR(f)) = min(csr_a(slot_LR(f)), f_minz(f))
          csr_a(slot_RL(f)) = min(csr_a(slot_RL(f)), f_minz(f))
        end do
      end if
      do ib_l = 1, nbc_lines
        if (bcl_f_cnt(ib_l) == 0) cycle
        if (line_bc(ib_l)%kind == BC_2D_STAGE .and. line_bc(ib_l)%use_init_stage) then
          if (len_trim(bcl_sa2d(ib_l)) > 0 .and. &
              trim(adjustl(bcl_sa2d(ib_l))) /= trim(adjustl(a2d_names(ia_idx)))) cycle
          zf = eval_ts(line_bc(ib_l), 0.0d0)
          k = bcl_f_start(ib_l)
          call fill_initial_stage(zf, bcl_f_idx(k:k+bcl_f_cnt(ib_l)-1), f_cells, f_minz, bc_fraction, &
                                  cell_min_z(:nreal), z_curr(:nreal), csr_ia, csr_ja, csr_a, act_flag, act_list)
        end if
      end do
      ! Initial dry or downstream stage if specified, plus all non-Stage exterior ghost cells
      do f = 1, nfaces
        if (is_internal(f)) cycle
        cL = f_cells(1, f) + 1; cR = f_cells(2, f) + 1
        j = face_bc_line(f)
        if (j > 0) then
          if (line_bc(j)%kind == BC_2D_STAGE) then
            if (cL > nreal .and. cL <= ntot_cells) z_curr(cL) = eval_ts(line_bc(j), 0.0d0)
            if (cR > nreal .and. cR <= ntot_cells) z_curr(cR) = eval_ts(line_bc(j), 0.0d0)
            cycle
          end if
        end if
        if (cL >= 1 .and. cL <= nreal .and. cR > nreal .and. cR <= ntot_cells) z_curr(cR) = max(f_minz(f), z_curr(cL))
        if (cR >= 1 .and. cR <= nreal .and. cL > nreal .and. cL <= ntot_cells) z_curr(cL) = max(f_minz(f), z_curr(cR))
      end do
      z_prev = z_curr; u_face = 0.0d0; q_face = 0.0d0
      ws_max(:,1) = real(z_curr, c_float); ws_max(:,2) = 0.0_c_float
      ws_min = ws_max; fv_max = 0.0_c_float; fv_min = 0.0_c_float
      cell_max_err = 0.0d0; cell_last_it = 0; cell_cum_it = 0

      do i = 1, nreal
        call cell_vol_area_2d(i, ve_info, ve_vals, cell_surf(i), cell_min_z(i), z_curr(i), vol_prev(i), a_w)
        vol_start = vol_start + vol_prev(i)
      end do

      allocate(out_ws(ntot_cells, n_out), out_fv(nfaces, n_out))
      allocate(comp_outer(1, n_out), comp_inner(1, n_out), comp_tot(1, n_out), comp_vol(1, n_out))
      allocate(comp_verr(1, n_out), comp_maxv(1, n_out), comp_maxw(1, n_out), comp_minw(1, n_out))
      allocate(comp_pct(1, n_out), comp_dt(1, n_out), comp_maxres(1, n_out), comp_maxcorr(1, n_out))

      out_ws(:, 1) = real(z_curr, c_float)
      out_fv(:, 1) = 0.0_c_float
      comp_outer(1, 1) = 0.0; comp_inner(1, 1) = 0.0; comp_tot(1, 1) = 0.0
      comp_vol(1, 1) = real(vol_start / params%vol_div, c_float); comp_verr(1, 1) = 0.0
      comp_maxv(1, 1) = 0.0; comp_maxw(1, 1) = real(maxval(z_curr(1:nreal)), c_float)
      comp_minw(1, 1) = real(minval(z_curr(1:nreal)), c_float)
      comp_pct(1, 1) = 0.0; comp_dt(1, 1) = real(dt, c_float)
      comp_maxres(1, 1) = 0.0; comp_maxcorr(1, 1) = 0.0
      out_idx = 1

      n_ic = 0
      ramp_steps = 1.d0
      if (ic_hours > 0.0d0 .and. dt > 0.0d0) then
        ! Resolve short ramps with at least 100 intervals, without extending
        ! the specified warm-up period or changing the production time step.
        n_ic = max(100, nint(ic_hours * 3600.0d0 / dt))
        dt = ic_hours * 3600.0d0 / dble(n_ic)
        ramp_steps = max(1.d0, ramp_fraction * dble(n_ic))
        if (equation /= 0) ramp_steps = anint(ramp_steps)
      end if

#ifdef RAS_WITH_SEDIMENT
      call sed_2d_init(fid, trim(adjustl(a2d_names(ia_idx))), nreal, nfaces, n_out, &
                       cell_min_z(1:nreal), params, sed_cfg, sed2d, m_ve)
      if (sed2d%active .and. sed2d%move_bed) call init_bed_geometry(sed2d, cell_surf, ve_info, ve_vals)
      warm_count = 0
      if (sed2d%active) then
        allocate(sed_flow(nfaces), sed_area(nfaces), sed_bc_flow(max(1, nbc_lines)), bed_volume_change(nreal))
        call reset_sediment_interval()
        sed_period = max(base_dt, params%out_dt_sec)
        warm_seconds = [sed_cfg%conc_warmup_sec, sed_cfg%grad_warmup_sec, sed_cfg%bed_warmup_sec]
        do phase = 1, 3
          if (warm_seconds(phase) <= 0.0d0) cycle
          warm_count(phase) = max(1, nint(warm_seconds(phase)/dt))
          warm_dt(phase) = warm_seconds(phase)/dble(warm_count(phase))
        end do
        n_ic = n_ic + sum(warm_count)
      end if
      warm_start = [-sum(warm_count), -sum(warm_count(2:3)), -warm_count(3)]
      ! Without warmup, step 0 is never visited; match the hydro t0 frame here.
      if (n_ic == 0) call sed_2d_record_out(sed2d, nfaces, f_cells_1b)
#endif

      if (n_ic == 0) call record_gate_flows(1, 0.0d0)
      ! Time-stepping loop (steps <= 0 run 2D Initial Conditions ramp/warmup)
      do step = 1 - n_ic, n_steps
        theta_2d = max(0.6d0, min(1.0d0, merge(theta_warm, theta_run, step <= 0)))
        if (step <= 0) then
          t_curr = 0.0d0
          ! DWE and SWE-ELM sample inflow at the start of each warm-up step.
          ramp_w = min(1.d0, dble(step+n_ic-merge(1,0,equation <= 1))/ramp_steps)
#ifdef RAS_WITH_SEDIMENT
          ! Continue routing at the initial boundary values after the hydraulic ramp.
          if (step > warm_start(1)) then
            phase = count(step > warm_start)
            dt = warm_dt(phase)
            ramp_w = 1.0d0
          end if
#endif
          rain_fts = 0.0d0
        else
          call integration_step(step, out_stride, base_dt, duration_sec, output_dt, t_curr, dt)
          ramp_w = 1.0d0
          if (precip_idx > 0) then
            rain_fts = max(0.0d0, eval_ts(bcs(precip_idx), t_curr)) / &
                       merge(1000.0d0 * 3600.0d0, 12.0d0 * 3600.0d0, params%is_si)
          else if (h5_precip_bc%n_pts > 0) then
            rain_fts = max(0.0d0, eval_ts(h5_precip_bc, t_curr)) / &
                       merge(1000.0d0 * 3600.0d0, 12.0d0 * 3600.0d0, params%is_si)
          else
            rain_fts = 0.0d0
          end if
        end if
        do gate_idx = 1, gate_count
          j = gates(gate_idx)%gate%bc_idx
          gates(gate_idx)%gate%ctrl_open = eval_ts(bcs(j), t_curr)
        end do
        z_prev = z_curr
        do i = 1, nreal
          zf = z_prev(i)
#ifdef RAS_WITH_SEDIMENT
          zf = zf - dz_bed_cell(i)
#endif
          vol_prev(i) = 0.0d0
          cell_depth(i) = 0.0d0
          if (zf <= cell_min_z(i)) cycle
          call cell_vol_area_2d(i, ve_info, ve_vals, cell_surf(i), cell_min_z(i), zf, vol_prev(i), a_w, mixing_area)
          cell_depth(i) = vol_prev(i)/max(1.0d-12,mixing_area)
        end do

        ! Apply Stage BC values onto ghost cells (pre-indexed BC faces)
        do ib_l = 1, nbc_lines
          if (bcl_f_cnt(ib_l) == 0) cycle
          if (line_bc(ib_l)%kind /= BC_2D_STAGE) cycle
          bf_end = bcl_f_start(ib_l) + bcl_f_cnt(ib_l) - 1
          zf = eval_ts(line_bc(ib_l), t_curr)
          do bf_k = bcl_f_start(ib_l), bf_end
            f = bcl_f_idx(bf_k)
            cL = f_cells(1, f) + 1; cR = f_cells(2, f) + 1
            if (cL > nreal .and. cL <= ntot_cells) z_curr(cL) = zf
            if (cR > nreal .and. cR <= ntot_cells) z_curr(cR) = zf
          end do
        end do

        bc_flow_area = 0.0d0
        ! Distribute BC_2D_FLOW hydrographs across pre-indexed BC faces:
        ! - Check TW Stage uses the higher of normal depth and the downstream stage.
        ! - Without TW, use normal depth and the covered part of each face.
        !   Legacy files without coverage use the equal-flow fallback.
#ifdef RAS_WITH_SEDIMENT
        bc_line_q = 0.0d0
#endif
        do ib_l = 1, nbc_lines
          n_bc_f = bcl_f_cnt(ib_l)
          if (n_bc_f <= 0) cycle
          bf_end = bcl_f_start(ib_l) + n_bc_f - 1
          do bf_k = bcl_f_start(ib_l), bf_end
            bc_face_q(bcl_f_idx(bf_k)) = 0.0d0
          end do
          if (line_bc(ib_l)%kind /= BC_2D_FLOW) cycle
          if (len_trim(bcl_sa2d(ib_l)) > 0 .and. &
              trim(adjustl(bcl_sa2d(ib_l))) /= trim(adjustl(a2d_names(ia_idx)))) cycle
          q_target_bc = ramp_w * eval_ts(line_bc(ib_l), t_curr)
#ifdef RAS_WITH_SEDIMENT
          bc_line_q(ib_l) = q_target_bc
#endif
          if (abs(q_target_bc) <= 1.0d-12) cycle
          if (n_bc_f == 1 .and. .not. bcl_has_face_frac(ib_l)) then
            bc_face_q(bcl_f_idx(bcl_f_start(ib_l))) = q_target_bc
            cycle
          end if

          any_wet_bc = .false.
          z_lo_bc = 1.0d30
          coverage_sum = 0.d0
          do bf_k = bcl_f_start(ib_l), bf_end
            f = bcl_f_idx(bf_k)
            if (bc_fraction(f) <= 0.d0) cycle
            coverage_sum = coverage_sum + bc_fraction(f)
            z_lo_bc = min(z_lo_bc, f_minz(f))
            cL = f_cells(1, f) + 1; cR = f_cells(2, f) + 1
            c_p = merge(cL, cR, cL >= 1 .and. cL <= nreal)
            if (c_p >= 1 .and. c_p <= nreal) then
              if (z_curr(c_p) > f_minz(f) + 1.0d-4) any_wet_bc = .true.
            end if
          end do

          if ((.not. bcl_has_face_frac(ib_l)) .and. ((.not. bcl_use_tw_dist(ib_l)) .or. (.not. any_wet_bc))) then
            do bf_k = bcl_f_start(ib_l), bf_end
              bc_face_q(bcl_f_idx(bf_k)) = q_target_bc / dble(n_bc_f)
            end do
            cycle
          end if

          if (q_target_bc > 0.0d0) then
            ! When tailwater backs up the inlet it sets the boundary stage.
            ! Otherwise the energy slope supplies the normal-depth stage.
            z_mid_bc = 0.0d0
            w_sum = 0.0d0
            if (bcl_use_tw_dist(ib_l) .and. any_wet_bc) then
              do bf_k = bcl_f_start(ib_l), bf_end
                f = bcl_f_idx(bf_k)
                cL = f_cells(1, f) + 1; cR = f_cells(2, f) + 1
                c_p = merge(cL, cR, cL >= 1 .and. cL <= nreal)
                if (c_p >= 1 .and. c_p <= nreal) then
                  if (z_curr(c_p) > f_minz(f) + 1.0d-4) then
                    call face_props_2d(f, fa_info, fa_vals, f_nlen(3, f), dble(a2d_mann(ia_idx)), &
                                       z_curr(c_p), area_f, wp_f, mann_f, r_f)
                    if (area_f > 1.0d-10 .and. wp_f > 1.0d-10) then
                      k_bc = boundary_conveyance(f, area_f, wp_f, r_f, mann_f)
                      z_mid_bc = z_mid_bc + k_bc * z_curr(c_p)
                      w_sum = w_sum + k_bc
                    end if
                  end if
                end if
              end do
            end if
            if (w_sum > 1.0d-12) z_mid_bc = z_mid_bc / w_sum
            if (bcl_has_face_frac(ib_l) .or. w_sum <= 1.0d-12) then
              if (w_sum > 1.0d-12) z_lo_bc = max(z_lo_bc, z_mid_bc)
              s0_bc = line_bc(ib_l)%slope
              if (s0_bc <= 0.0d0) s0_bc = 1.0d-4
              z_mid_bc = z_lo_bc
              if (equation == 0 .and. bcl_has_face_frac(ib_l) .and. .not. bcl_use_tw_dist(ib_l)) then
                call normal_stage(ib_l, z_lo_bc, q_target_bc, s0_bc, z_mid_bc)
                last_normal_stage(ib_l) = z_mid_bc
              else if (boundary_discharge(ib_l, z_lo_bc, s0_bc) < q_target_bc) then
                z_hi_bc = z_lo_bc + 0.25d0
                do bi_it = 1, 16
                  if (boundary_discharge(ib_l, z_hi_bc, s0_bc) >= q_target_bc) exit
                  z_hi_bc = z_lo_bc + 2.0d0 * (z_hi_bc - z_lo_bc)
                end do
                do bi_it = 1, 36
                  z_mid_bc = 0.5d0 * (z_lo_bc + z_hi_bc)
                  if (boundary_discharge(ib_l, z_mid_bc, s0_bc) >= q_target_bc) then
                    z_hi_bc = z_mid_bc
                  else
                    z_lo_bc = z_mid_bc
                  end if
                end do
                z_mid_bc = 0.5d0 * (z_lo_bc + z_hi_bc)
              end if
            end if

            w_sum = 0.0d0
            do bf_k = bcl_f_start(ib_l), bf_end
              f = bcl_f_idx(bf_k)
              call face_props_2d(f, fa_info, fa_vals, f_nlen(3, f), dble(a2d_mann(ia_idx)), &
                                 z_mid_bc, area_f, wp_f, mann_f, r_f)
              if (area_f > 1.0d-10 .and. wp_f > 1.0d-10) then
                w_sum = w_sum + boundary_conveyance(f, area_f, wp_f, r_f, mann_f)
              end if
            end do
            do bf_k = bcl_f_start(ib_l), bf_end
              f = bcl_f_idx(bf_k)
              if (w_sum > 1.0d-12) then
                call face_props_2d(f, fa_info, fa_vals, f_nlen(3, f), dble(a2d_mann(ia_idx)), &
                                   z_mid_bc, area_f, wp_f, mann_f, r_f)
                if (area_f > 1.0d-10 .and. wp_f > 1.0d-10) then
                  k_bc = boundary_conveyance(f, area_f, wp_f, r_f, mann_f)
                  bc_flow_area(f) = area_f
                  bc_face_q(f) = q_target_bc * (k_bc / w_sum)
                end if
              else
                bc_face_q(f) = q_target_bc * bc_fraction(f) / coverage_sum
              end if
            end do
          else
            ! Negative outflow hydrograph: weight by current cell stage conveyance
            w_sum = 0.0d0
            do bf_k = bcl_f_start(ib_l), bf_end
              f = bcl_f_idx(bf_k)
              cL = f_cells(1, f) + 1; cR = f_cells(2, f) + 1
              c_p = merge(cL, cR, cL >= 1 .and. cL <= nreal)
              if (c_p < 1 .or. c_p > nreal) cycle
              call face_props_2d(f, fa_info, fa_vals, f_nlen(3, f), dble(a2d_mann(ia_idx)), &
                                 z_curr(c_p), area_f, wp_f, mann_f, r_f)
              if (area_f > 1.0d-10 .and. wp_f > 1.0d-10) then
                w_sum = w_sum + boundary_conveyance(f, area_f, wp_f, r_f, mann_f)
              end if
            end do
            do bf_k = bcl_f_start(ib_l), bf_end
              f = bcl_f_idx(bf_k)
              cL = f_cells(1, f) + 1; cR = f_cells(2, f) + 1
              c_p = merge(cL, cR, cL >= 1 .and. cL <= nreal)
              if (w_sum > 1.0d-12) then
                if (c_p < 1 .or. c_p > nreal) cycle
                call face_props_2d(f, fa_info, fa_vals, f_nlen(3, f), dble(a2d_mann(ia_idx)), &
                                   z_curr(c_p), area_f, wp_f, mann_f, r_f)
                if (area_f > 1.0d-10 .and. wp_f > 1.0d-10) then
                  k_bc = boundary_conveyance(f, area_f, wp_f, r_f, mann_f)
                  bc_face_q(f) = q_target_bc * (k_bc / w_sum)
                end if
              else
                bc_face_q(f) = q_target_bc * bc_fraction(f) / coverage_sum
              end if
            end do
          end if
        end do

        ! Explicit momentum terms use the velocity at the beginning of the step.
        if (equation >= 1) then
          u_face_iter = u_face
          if (trace_mesh) then
            call reconstruct_elm_velocity()
          else
#ifdef RAS_WITH_SEDIMENT
            call reconstruct_2d_cell_vel(nreal, ntot_cells, nfaces, f_cells, f_nlen, u_face, &
                                         cell_eff_minz, z_prev, vel_invm, cell_uc, cell_vc)
            call compute_2d_vel_grad(nreal, ntot_cells, nfaces, f_cells, is_internal, cell_xy, &
                                     cell_eff_minz, z_prev, cell_uc, cell_vc, grad_invm, grad_u, grad_v)
#else
            call reconstruct_2d_cell_vel(nreal, ntot_cells, nfaces, f_cells, f_nlen, u_face, &
                                         cell_min_z, z_prev, vel_invm, cell_uc, cell_vc)
            call compute_2d_vel_grad(nreal, ntot_cells, nfaces, f_cells, is_internal, cell_xy, &
                                     cell_min_z, z_prev, cell_uc, cell_vc, grad_invm, grad_u, grad_v)
#endif
          end if
          visc_acc = 0.0d0
          if (turbulence > 0) then
            do f = 1, nfaces
              if (.not. is_internal(f)) cycle
              cL = f_cells(1, f) + 1; cR = f_cells(2, f) + 1
#ifdef RAS_WITH_SEDIMENT
              dz_face_bed = 0.5d0 * (sed2d%subcell_dz(cL) + sed2d%subcell_dz(cR))
              if (z_prev(cL) <= f_minz(f) + dz_face_bed .and. z_prev(cR) <= f_minz(f) + dz_face_bed) cycle
              zf = subgrid_face_level(equation, z_prev(cL), z_prev(cR), cell_eff_minz(cL), &
                                      cell_eff_minz(cR), f_minz(f) + dz_face_bed)
              call face_props_2d(f, fa_info, fa_vals, f_nlen(3, f), dble(a2d_mann(ia_idx)), zf - dz_face_bed, area_f, wp_f, mann_f, r_f)
#else
              if (z_prev(cL) <= f_minz(f) .and. z_prev(cR) <= f_minz(f)) cycle
              zf = subgrid_face_level(equation, z_prev(cL), z_prev(cR), cell_min_z(cL), cell_min_z(cR), f_minz(f))
              call face_props_2d(f, fa_info, fa_vals, f_nlen(3, f), dble(a2d_mann(ia_idx)), zf, area_f, wp_f, mann_f, r_f)
#endif
              if (area_f <= 1.0d-9) cycle
              if (equation /= 1) r_f = area_f/wp_f
              d_lr = f_dist(f)
              nx_f = f_nlen(1, f); ny_f = f_nlen(2, f)
              u_tmp = 0.5d0 * ((cell_uc(cL) + cell_uc(cR)) * (-ny_f) + (cell_vc(cL) + cell_vc(cR)) * nx_f)
              if (trace_mesh) u_tmp = u_face_t(f)
              v_mag_f = hypot(u_face(f), u_tmp)
              u_star_f = sqrt(g) * mann_f * v_mag_f / max(1.0d-4, phi_u * (r_f ** (1.0d0 / 6.0d0)))
              mixing_normal = mixing_trans + (mixing_long - mixing_trans) * (u_face(f) / max(1.0d-12,v_mag_f))**2
              ! Use the projected center spacing for the diffusion limit and
              ! the local polygon area for the Smagorinsky filter width.
              weight_left = 0.5d0
              mixing_depth = r_f
              filter_width = d_lr
              if (trace_mesh) then
                weight_left = min(1.0d0, face_offset(1,f)/d_lr)
                weight_right = 1.0d0-weight_left
                mixing_depth = weight_left*cell_depth(cL) + weight_right*cell_depth(cR)
                filter_width = sqrt(weight_left*polygon_area(cL) + weight_right*polygon_area(cR))
              end if
              strain_u = weight_left*grad_u(:,cL) + (1.0d0-weight_left)*grad_u(:,cR)
              strain_v = weight_left*grad_v(:,cL) + (1.0d0-weight_left)*grad_v(:,cR)
              nu_t_f = swe_elm_eddy_visc(u_star_f, mixing_depth, d_lr, dt, mixing_normal, smag_coeff, &
                                         strain_u(1), strain_u(2), strain_v(1), strain_v(2), filter_width)
              if (nu_t_f > 0.0d0) then
                w_n = nu_t_f * area_f / d_lr
                visc_acc(1, cL) = visc_acc(1, cL) + w_n * (cell_uc(cR) - cell_uc(cL))
                visc_acc(2, cL) = visc_acc(2, cL) + w_n * (cell_vc(cR) - cell_vc(cL))
                visc_acc(1, cR) = visc_acc(1, cR) - w_n * (cell_uc(cR) - cell_uc(cL))
                visc_acc(2, cR) = visc_acc(2, cR) - w_n * (cell_vc(cR) - cell_vc(cL))
              end if
            end do
            do i = 1, nreal
              if (vol_prev(i) <= 1.0d-4 * cell_surf(i)) then
                visc_acc(:,i) = 0.0d0
              else if (trace_mesh .and. turbulence == 2) then
                ! Store flux divergence per horizontal area. The interpolated
                ! face depth divides the weighted sum of the two divergences.
                visc_acc(:,i) = visc_acc(:,i)/polygon_area(i)
              else
                visc_acc(:,i) = visc_acc(:,i)/vol_prev(i)
              end if
            end do
          end if
          if (trace_mesh) call prepare_elm_transport()
          call update_momentum_rhs()
        end if

        ! USACE 7.0 DWE, eqs. 1-4. Evaluate the face table once at time n.
        ! The implicit solve changes cell storage and the pressure difference.
        if (equation == 0 .and. .not. mesh_loaded) then
          face_crest = f_minz
#ifdef RAS_WITH_SEDIMENT
          do f = 1, nfaces
            if (.not. is_internal(f)) cycle
            cL = f_cells(1,f) + 1
            cR = f_cells(2,f) + 1
            face_crest(f) = f_minz(f) + 0.5d0 * (sed2d%subcell_dz(cL) + sed2d%subcell_dz(cR))
          end do
          call compute_2d_grad_z(nreal, ntot_cells, nfaces, f_cells, is_internal, &
               cell_xy, face_crest, cell_eff_minz, z_prev, grad_invm, grad_rhs, grad_z)
#else
          call compute_2d_grad_z(nreal, ntot_cells, nfaces, f_cells, is_internal, &
               cell_xy, face_crest, cell_min_z, z_prev, grad_invm, grad_rhs, grad_z)
#endif
          do ib_l = 1, nbc_lines
            if (bcl_f_cnt(ib_l) == 0) cycle
            if (line_bc(ib_l)%kind /= BC_2D_STAGE) cycle
            k = bcl_f_start(ib_l)
            call add_stage_gradients(bcl_f_idx(k:k+bcl_f_cnt(ib_l)-1), f_cells, f_nlen, f_dist, &
                                     f_minz, z_prev, grad_invm, grad_z)
          end do
        end if
        f_area_wet = 0.0d0
        linear_iterations = 0
        z_iter = z_curr
        cell_last_it = 0
        last_correction = 0.0_c_float
        do outer_it = 1, max(1, max_outer)
          if (outer_it > 1 .and. trace_mesh) then
            call update_tangent_velocity()
            call update_momentum_rhs()
          end if
          csr_a = 0.0d0
          rhs   = 0.0d0
          act_flag = .false.

          ! Diagonal volume accumulation & volume residual (+ precipitation & pipe inlet sink)
#ifdef RAS_WITH_SEDIMENT
          call win32_par_eval_2d_cells(int(nreal, c_int32_t), 1_c_int32_t, dt, rain_fts, &
               ve_info, ve_vals, cell_surf, cell_min_z, cell_eff_minz, dz_bed_cell, &
               z_iter, vol_prev, csr_diag, csr_a, rhs, act_flag_i32)
#else
          call win32_par_eval_2d_cells(int(nreal, c_int32_t), 0_c_int32_t, dt, rain_fts, &
               ve_info, ve_vals, cell_surf, cell_min_z, cell_min_z, dummy_dbl, &
               z_iter, vol_prev, csr_diag, csr_a, rhs, act_flag_i32)
#endif
          do i = 1, nreal
            act_flag(i) = (act_flag_i32(i) /= 0_c_int32_t)
          end do
          if (step > 0 .and. p2d_active) then
            do ic_c = 1, p2d_n_conn
              if (p2d_conn_area(ic_c) == ia_idx) then
                c_p = p2d_conn_cell(ic_c)
                if (c_p >= 1 .and. c_p <= nreal) then
                  call eval_pipe_inlet_capture(ic_c, z_iter(c_p), g, q_inl_c, dq_inl_dz)
                  if (q_inl_c > 0.0d0) then
                    csr_a(csr_diag(c_p)) = csr_a(csr_diag(c_p)) + dq_inl_dz
                    rhs(c_p) = rhs(c_p) - q_inl_c
                    act_flag(c_p) = .true.
                  end if
                end if
              end if
            end do
          end if

          if (equation /= 0 .or. outer_it == 1) then
            ! Hydraulic Reference, SWE-ELM solution steps 6-9. Lag the
            ! half-time geometry for each solve, including velocity recovery.
            z_half = z_prev
            if (equation /= 0) z_half = 0.5d0*(z_prev+z_iter)
#ifdef RAS_WITH_SEDIMENT
            call win32_par_eval_2d_faces(int(nfaces, c_int32_t), &
                 int(equation, c_int32_t), non_newt_i32, 1_c_int32_t, &
                 phi_u, g, dt, theta_2d, dble(a2d_mann(ia_idx)), params%viscosity_k, params%yield_stress, &
                 f_cells, is_internal_i32, z_half, cell_eff_minz, sed2d%subcell_dz, &
                 f_minz, f_dist, f_nlen, fa_info, fa_vals, &
                 u_elm_rhs, u_face_t, u_face_iter, face_cf_buf, face_qf_buf, f_area_wet, face_act_buf)
#else
            call win32_par_eval_2d_faces(int(nfaces, c_int32_t), &
                 int(equation, c_int32_t), non_newt_i32, 0_c_int32_t, &
                 phi_u, g, dt, theta_2d, dble(a2d_mann(ia_idx)), params%viscosity_k, params%yield_stress, &
                 f_cells, is_internal_i32, z_half, cell_min_z, dummy_dbl, &
                 f_minz, f_dist, f_nlen, fa_info, fa_vals, &
                 u_elm_rhs, u_face_t, u_face_iter, face_cf_buf, face_qf_buf, f_area_wet, face_act_buf)
#endif
            if (equation == 0) call finish_diffusion_faces()
          end if
          do f = 1, nfaces
            cL = f_cells(1, f) + 1; cR = f_cells(2, f) + 1

            if (is_internal(f)) then
              if (face_act_buf(f) == 0_c_int32_t) cycle
              cf  = face_cf_buf(f)
              q_f = face_qf_buf(f)
              q_f = q_f + cf * (z_iter(cL) - z_iter(cR))
              if (equation /= 0) then
                q_f = theta_2d*q_f + (1.0d0-theta_2d)*f_area_wet(f)*u_face(f)
                cf = theta_2d*cf
              end if
              ! Add to CSR: +C_f on diags, -C_f on off-diags; flux Q_f from cL to cR
              csr_a(csr_diag(cL)) = csr_a(csr_diag(cL)) + cf
              csr_a(csr_diag(cR)) = csr_a(csr_diag(cR)) + cf
              if (slot_LR(f) > 0) csr_a(slot_LR(f)) = csr_a(slot_LR(f)) - cf
              if (slot_RL(f) > 0) csr_a(slot_RL(f)) = csr_a(slot_RL(f)) - cf
              rhs(cL) = rhs(cL) - q_f
              rhs(cR) = rhs(cR) + q_f
              act_flag(cL) = .true.
              act_flag(cR) = .true.

            else if (face_bc_line(f) > 0) then
              j = face_bc_line(f)
              ! Identify real cell cL vs ghost cell cR
              if (cL > nreal .and. cR >= 1 .and. cR <= nreal) then
                k = cR; cR = cL; cL = k
              end if
              if (cL < 1 .or. cL > nreal) cycle
              d_lr = f_dist(f)

              if (line_bc(j)%kind == BC_2D_FLOW) then
                q_f = bc_face_q(f)
                if (abs(q_f) > 0.0d0) then
                  rhs(cL) = rhs(cL) + q_f
                  act_flag(cL) = .true.
                end if
              else if (line_bc(j)%kind == BC_2D_STAGE) then
                if (cR <= nreal .or. cR > ntot_cells) cycle
                call stage_flux(f, cL, cR, z_iter(cL), z_curr(cR), area_f, cf, q_f)
                if (equation /= 0) then
                  f_area_wet(f) = area_f
                  face_cf_buf(f) = cf
                  face_qf_buf(f) = q_f - cf*(z_iter(cL)-z_curr(cR))
                  u_tmp = merge(u_face(f),-u_face(f),f_cells(1,f)+1 == cL)
                  q_f = theta_2d*q_f + (1.0d0-theta_2d)*area_f*u_tmp
                  cf = theta_2d*cf
                end if
                if (area_f <= 1.0d-9) cycle
                csr_a(csr_diag(cL)) = csr_a(csr_diag(cL)) + cf
                rhs(cL) = rhs(cL) - q_f
                act_flag(cL) = .true.
              else if (line_bc(j)%kind == BC_2D_NORMAL) then
                if (z_iter(cL) <= cell_min_z(cL) + 1.0d-5) cycle
                zf = z_iter(cL)
                call face_props_2d(f, fa_info, fa_vals, f_nlen(3, f), dble(a2d_mann(ia_idx)), zf, area_f, wp_f, mann_f)
                if (area_f > 1.0d-9) then
                  r_f = area_f / max(1.0d-4, wp_f)
                  k_f = (phi_u / mann_f) * area_f * (r_f ** (2.d0/3.d0))
                  q_f = k_f * sqrt(max(1.0d-6, line_bc(j)%slope))
                  cf = q_f / max(0.05d0, r_f)
                  csr_a(csr_diag(cL)) = csr_a(csr_diag(cL)) + cf
                  rhs(cL) = rhs(cL) - q_f
                  act_flag(cL) = .true.
                end if
              end if
            end if
          end do

          gate_flow_active = .false.
          do gate_idx = 1, gate_count
            call add_gate_exchange(gates(gate_idx))
          end do
          n_act = 0
          volume_residual = 0.0d0
          max_rhs_abs = 0.0d0
          do i = 1, nreal
            if (act_flag(i)) then
              ! Exact chord dV/dz for dry-to-wet cells receiving inflow prevents convex V-E Newton overshoot
#ifdef RAS_WITH_SEDIMENT
              if (z_iter(i) <= cell_eff_minz(i) + 1.0d-6 .and. rhs(i) > 0.0d0) then
                v_c = rhs(i) * dt
                z_new = cell_z_from_vol_2d(i, ve_info, ve_vals, cell_surf(i), cell_min_z(i), v_c) + dz_bed_cell(i)
                a_w = min(cell_surf(i), v_c / max(1.0d-4, z_new - cell_eff_minz(i)))
                if (a_w / dt > csr_a(csr_diag(i))) csr_a(csr_diag(i)) = a_w / dt
              end if
#else
              if (z_iter(i) <= cell_min_z(i) + 1.0d-6 .and. rhs(i) > 0.0d0) then
                v_c = rhs(i) * dt
                z_new = cell_z_from_vol_2d(i, ve_info, ve_vals, cell_surf(i), cell_min_z(i), v_c)
                a_w = min(cell_surf(i), v_c / max(1.0d-4, z_new - cell_min_z(i)))
                if (a_w / dt > csr_a(csr_diag(i))) csr_a(csr_diag(i)) = a_w / dt
              end if
#endif
              n_act = n_act + 1
              act_list(n_act) = i
              max_rhs_abs = max(max_rhs_abs, abs(rhs(i)))
              volume_residual = max(volume_residual, abs(rhs(i)) * dt / cell_surf(i))
            end if
          end do
          if (n_act == 0 .or. (max_rhs_abs < 1.0d-10 .and. volume_residual < volume_tol)) then
            iters_used = 0; rel_res = 0.0d0; converged = .true.
            vol_err_step = 0.0d0
            exit
          end if
          call pcg_active_csr(nreal, n_act, act_list, csr_ia, csr_ja, csr_diag, csr_a, rhs, dz_vec, &
               1.0d-5, max(200, min(600, n_act)), iters_used, rel_res, converged, pcg_dinv, pcg_r, pcg_z, pcg_p, pcg_v)
          linear_iterations = linear_iterations + iters_used

          vol_err_step = 0.0d0
          ! During initialization evaluate the volume error after the linear
          ! solve. A gate linearized only on the donor still needs the next
          ! continuity residual to check both sides of the transfer.
          check_storage = equation /= 0 .or. (step <= 0 .and. .not. gate_flow_active)
          if (check_storage) volume_residual = 0.0d0
          do ka = 1, n_act
            i = act_list(ka)
            dh = dz_vec(i)
            if (equation /= 0) then
              dh = max(-5.0d0, min(5.0d0, dh))
            end if
#ifdef RAS_WITH_SEDIMENT
            if (z_iter(i) + dh < cell_eff_minz(i) .and. z_iter(i) > cell_eff_minz(i) + 0.05d0) then
              dh = 0.5d0 * (cell_eff_minz(i) - z_iter(i))
            end if
            z_new = max(cell_eff_minz(i), z_iter(i) + dh)
#else
            if (z_iter(i) + dh < cell_min_z(i) .and. z_iter(i) > cell_min_z(i) + 0.05d0) then
              dh = 0.5d0 * (cell_min_z(i) - z_iter(i))
            end if
            z_new = max(cell_min_z(i), z_iter(i) + dh)
#endif
            if (check_storage) then
              ! Include the storage error when the correction crosses a knot
              ! in the volume curve. A limited correction needs a new solve.
              bed_offset = 0.0d0
#ifdef RAS_WITH_SEDIMENT
              bed_offset = dz_bed_cell(i)
#endif
              storage_error = 0.0d0
              if (ve_info(2,i) >= 2) then
                call cell_vol_area_2d(i, ve_info, ve_vals, cell_surf(i), cell_min_z(i), &
                                      z_iter(i)-bed_offset, volume_before, storage_slope)
                call cell_vol_area_2d(i, ve_info, ve_vals, cell_surf(i), cell_min_z(i), &
                                      z_new-bed_offset, volume_after, a_w)
                storage_error = volume_after-volume_before-storage_slope*dz_vec(i)
              end if
              volume_residual = max(volume_residual, abs(pcg_r(i)*dt-storage_error)/cell_surf(i))
              if (z_new /= z_iter(i)+dz_vec(i)) converged = .false.
            end if
            vol_err_step = max(vol_err_step, abs(z_new - z_iter(i)))
            last_correction(i) = real(abs(z_new - z_iter(i)), c_float)
            z_iter(i) = z_new
            cell_cum_it(i) = cell_cum_it(i) + 1
            cell_last_it(i) = outer_it
          end do
          if (equation /= 0) then
            ! Recover the new velocity with exactly the area, friction and
            ! pressure coefficient used by this iteration's continuity system.
            do f = 1, nfaces
              if (f_area_wet(f) <= 1.0d-9) cycle
              cL = f_cells(1,f)+1
              cR = f_cells(2,f)+1
              if (.not. is_internal(f) .and. cL > nreal) then
                q_f = -face_qf_buf(f) + face_cf_buf(f)*(z_iter(cL)-z_iter(cR))
              else
                q_f = face_qf_buf(f) + face_cf_buf(f)*(z_iter(cL)-z_iter(cR))
              end if
              u_face_iter(f) = q_f/f_area_wet(f)
              if (trace_mesh) u_face_iter(f) = 0.5d0*(u_face(f)+u_face_iter(f))
            end do
          end if
          if (converged .and. vol_err_step < ws_tol .and. volume_residual < volume_tol) then
            if (equation == 0 .and. check_storage) exit
            if (volume_residual < 1.d-3) exit
          end if
        end do

        outer_it = min(outer_it, max(1, max_outer))
        z_curr(1:nreal) = z_iter(1:nreal)
        do f = 1, nfaces
          if (is_internal(f)) cycle
          cL = f_cells(1, f) + 1; cR = f_cells(2, f) + 1
          j = face_bc_line(f)
          if (j > 0) then
            if (line_bc(j)%kind == BC_2D_STAGE) cycle
          end if
          if (cL >= 1 .and. cL <= nreal .and. cR > nreal .and. cR <= ntot_cells) z_curr(cR) = max(f_minz(f), z_curr(cL))
          if (cR >= 1 .and. cR <= nreal .and. cL > nreal .and. cL <= ntot_cells) z_curr(cL) = max(f_minz(f), z_curr(cR))
        end do
        area_max_err = max(area_max_err, vol_err_step)

        days = real(t_curr / 86400.0d0, c_float)
        ! Update face velocities & accumulate boundary fluxes
        max_vel_step = 0.0d0
        q_face = 0.0d0
        do f = 1, nfaces
          cL = f_cells(1, f) + 1; cR = f_cells(2, f) + 1
          if (is_internal(f)) then
            u_face(f) = 0.0d0
            if (face_act_buf(f) /= 0) then
              q_face(f) = face_qf_buf(f) + face_cf_buf(f) * (z_curr(cL) - z_curr(cR))
              u_face(f) = q_face(f) / f_area_wet(f)
            end if
          else if (face_bc_line(f) > 0) then
            d_lr = f_dist(f)
            j = face_bc_line(f)
            if (line_bc(j)%kind /= 0) then
              k = 0
              if (cL > nreal .and. cR >= 1 .and. cR <= nreal) then; k = cR; cR = cL; cL = k; end if
              if (line_bc(j)%kind == BC_2D_FLOW) then
                q_f = bc_face_q(f)
                flux_in = flux_in + max(0.0d0, q_f) * dt
                flux_out = flux_out + max(0.0d0, -q_f) * dt
                if (abs(q_f) > 1.0d-12) then
                  if (z_curr(cL) > f_minz(f) + 1.0d-4) then
                    call face_props_2d(f, fa_info, fa_vals, f_nlen(3, f), dble(a2d_mann(ia_idx)), z_curr(cL), area_f, wp_f, mann_f)
                  else
                    area_f = 0.0d0
                  end if
                  ! Use the same boundary stage for the discharge split and
                  ! the incoming momentum, including at a partially wet bank.
                  if ((equation == 1 .or. bcl_has_face_frac(face_bc_line(f))) .and. bc_flow_area(f) > 1.0d-9) then
                    area_f = bc_flow_area(f)
                  end if
#ifdef RAS_WITH_SEDIMENT
                  f_area_wet(f) = area_f
#endif
                  if (.not. (bcl_use_tw_dist(face_bc_line(f)) .or. bcl_has_face_frac(face_bc_line(f)))) then
                    u_face(f) = 0.0d0
                  else if (area_f > 1.0d-4) then
                    u_face(f) = merge(q_f / area_f, -q_f / area_f, k /= 0)
                  else
                    u_face(f) = 0.0d0
                  end if
                else
                  u_face(f) = 0.0d0
                end if
#ifdef RAS_WITH_SEDIMENT
                q_face(f) = merge(q_f, -q_f, k /= 0)
#endif
              else if (line_bc(j)%kind == BC_2D_STAGE) then
                if (cL < 1 .or. cL > nreal .or. cR <= nreal .or. cR > ntot_cells) cycle
                if (equation == 0) then
                  call stage_flux(f, cL, cR, z_curr(cL), z_curr(cR), area_f, cf, q_f)
                else
                  area_f = f_area_wet(f)
                  q_f = face_qf_buf(f) + face_cf_buf(f)*(z_curr(cL)-z_curr(cR))
                end if
                u_tmp = merge(-u_face(f),u_face(f),k /= 0)
                u_face(f) = 0.0d0
                if (area_f > 1.0d-9) u_face(f) = merge(-q_f, q_f, k /= 0) / area_f
#ifdef RAS_WITH_SEDIMENT
                f_area_wet(f) = area_f
                q_face(f) = merge(-q_f, q_f, k /= 0)
#endif
                if (equation /= 0) q_f = theta_2d*q_f + (1.0d0-theta_2d)*area_f*u_tmp
                flux_out = flux_out + max(0.0d0, q_f) * dt
                flux_in = flux_in + max(0.0d0, -q_f) * dt
              else if (line_bc(j)%kind == BC_2D_NORMAL) then
                if (z_curr(cL) <= cell_min_z(cL) + 1.0d-5) then
                  u_face(f) = 0.0d0
#ifdef RAS_WITH_SEDIMENT
                  q_face(f) = 0.0d0
#endif
                else
                  zf = z_curr(cL)
                  call face_props_2d(f, fa_info, fa_vals, f_nlen(3, f), dble(a2d_mann(ia_idx)), zf, area_f, wp_f, mann_f)
#ifdef RAS_WITH_SEDIMENT
                  f_area_wet(f) = area_f
#endif
                  if (area_f > 1.0d-9) then
                    r_f = area_f / max(1.0d-4, wp_f)
                    k_f = (phi_u / mann_f) * area_f * (r_f ** (2.d0/3.d0))
                    q_f = k_f * sqrt(max(1.0d-6, line_bc(j)%slope))
                    u_face(f) = merge(-q_f / area_f, q_f / area_f, k /= 0)
#ifdef RAS_WITH_SEDIMENT
                    q_face(f) = merge(-q_f, q_f, k /= 0)
#endif
                    flux_out = flux_out + q_f * dt
                  else
                    u_face(f) = 0.0d0
#ifdef RAS_WITH_SEDIMENT
                    q_face(f) = 0.0d0
#endif
                  end if
                end if
              end if
            end if
          end if
          if (step > 0) then
            velocity = real(u_face(f), c_float)
            if (abs(velocity) > abs(fv_max(f,1))) fv_max(f,:) = [velocity, days]
            if (abs(velocity) < abs(fv_min(f,1))) fv_min(f,:) = [velocity, days]
          end if
          max_vel_step = max(max_vel_step, abs(u_face(f)))
        end do

#ifdef RAS_WITH_SEDIMENT
        if (sed2d%active .and. (step > warm_start(1) .or. (step == 0 .and. sed_cfg%capacity_only))) then
          phase = count(step > warm_start)
          call advance_sediment(phase)
        end if
#endif
        if (step <= 0) then
          if (step == 0) then
            flux_in = 0.0d0; flux_out = 0.0d0; area_max_err = 0.0d0
            ws_max(:,1) = real(z_curr, c_float); ws_min = ws_max
            fv_max(:,1) = real(u_face, c_float); fv_min = fv_max
            cell_max_err = 0.0d0; cell_cum_it = 0; cell_last_it = 0
            vol_start = 0.0d0; j = 0
            do i = 1, nreal
#ifdef RAS_WITH_SEDIMENT
              call cell_vol_area_2d(i, ve_info, ve_vals, cell_surf(i), cell_min_z(i), z_curr(i) - dz_bed_cell(i), cell_vol(i), cell_area_wet(i))
              vol_start = vol_start + cell_vol(i)
              if (z_curr(i) > cell_eff_minz(i) + 1.0d-4) j = j + 1
#else
              call cell_vol_area_2d(i, ve_info, ve_vals, cell_surf(i), cell_min_z(i), z_curr(i), a_w, v_c)
              vol_start = vol_start + a_w
              if (z_curr(i) > cell_min_z(i) + 1.0d-4) j = j + 1
#endif
            end do
#ifdef RAS_WITH_SEDIMENT
            bed_displacement = 0.0d0
            sed2d%tot_mass_in = 0.0d0
            sed2d%tot_mass_out = 0.0d0
            sed2d%tot_mass_bed = 0.0d0
            sed2d%init_water_mass = sed2d%tot_water_mass
            call sed_2d_record_out(sed2d, nfaces, f_cells_1b)
#endif
            call record_gate_flows(1, 0.0d0)
            out_ws(:, 1) = real(z_curr, c_float)
            out_fv(:, 1) = real(u_face, c_float)
            comp_outer(1, 1) = real(outer_it, c_float)
            comp_inner(1, 1) = real(iters_used, c_float)
            comp_tot(1, 1)   = real(linear_iterations, c_float)
            comp_vol(1, 1)   = real(vol_start / params%vol_div, c_float)
            comp_verr(1, 1)  = 0.0_c_float
            comp_maxv(1, 1)  = real(max_vel_step, c_float)
            comp_maxw(1, 1)  = real(maxval(z_curr(1:nreal)), c_float)
            comp_minw(1, 1)  = real(minval(z_curr(1:nreal)), c_float)
            comp_pct(1, 1)   = real(100.0d0 * dble(j) / dble(max(1, nreal)), c_float)
            comp_dt(1, 1)    = real(dt, c_float)
            comp_maxres(1, 1)  = real(volume_residual, c_float)
            comp_maxcorr(1, 1) = real(vol_err_step, c_float)
          end if
          cycle
        end if

        if (step > 0) then
          if (rain_fts > 0.0d0) flux_in = flux_in + rain_fts * sum(cell_surf(1:nreal)) * dt
          if (p2d_active .and. step <= p2d_n_steps) then
            do ic_c = 1, p2d_n_conn
              if (p2d_conn_area(ic_c) == ia_idx) then
                c_p = p2d_conn_cell(ic_c)
                if (c_p >= 1 .and. c_p <= nreal) then
                  call eval_pipe_inlet_capture(ic_c, z_curr(c_p), g, q_inl_c, dq_inl_dz)
                  if (q_inl_c > 0.0d0) then
                    j = p2d_conn_node(ic_c)
                    if (j >= 1 .and. j <= size(p2d_inlet_q, 1)) then
                      p2d_inlet_q(j, step) = p2d_inlet_q(j, step) + q_inl_c
                    end if
                    flux_out = flux_out + q_inl_c * dt
                  end if
                end if
              end if
            end do
          end if
        end if

        do i = 1, nreal
          stage = real(z_curr(i), c_float)
          if (stage > ws_max(i,1)) ws_max(i,:) = [stage, days]
          if (stage < ws_min(i,1)) ws_min(i,:) = [stage, days]
          if (cell_last_it(i) == outer_it .and. last_correction(i) > cell_max_err(i,1)) then
            cell_max_err(i,:) = [last_correction(i), days]
          end if
        end do

        if (mod(step, out_stride) == 0 .or. step == n_steps) then
          out_idx = out_idx + 1
          call record_gate_flows(out_idx, t_curr)
          out_ws(:, out_idx) = real(z_curr, c_float)
          out_fv(:, out_idx) = real(u_face, c_float)
          vol_cur = 0.0d0; j = 0
          do i = 1, nreal
#ifdef RAS_WITH_SEDIMENT
            call cell_vol_area_2d(i, ve_info, ve_vals, cell_surf(i), cell_min_z(i), z_curr(i) - dz_bed_cell(i), a_w, v_c)
            vol_cur = vol_cur + a_w
            if (z_curr(i) > cell_eff_minz(i) + 1.0d-4) j = j + 1
#else
            call cell_vol_area_2d(i, ve_info, ve_vals, cell_surf(i), cell_min_z(i), z_curr(i), a_w, v_c)
            vol_cur = vol_cur + a_w
            if (z_curr(i) > cell_min_z(i) + 1.0d-4) j = j + 1
#endif
          end do
#ifdef RAS_WITH_SEDIMENT
          call sed_2d_record_out(sed2d, nfaces, f_cells_1b)
#endif
          comp_outer(1, out_idx) = real(outer_it, c_float)
          comp_inner(1, out_idx) = real(iters_used, c_float)
          comp_tot(1, out_idx)   = real(linear_iterations, c_float)
          comp_vol(1, out_idx)   = real(vol_cur / params%vol_div, c_float)
          comp_verr(1, out_idx)  = real((vol_cur - vol_start + bed_displacement - (flux_in - flux_out)) / params%vol_div, c_float)
          comp_maxv(1, out_idx)  = real(max_vel_step, c_float)
          comp_maxw(1, out_idx)  = real(maxval(z_curr(1:nreal)), c_float)
          comp_minw(1, out_idx)  = real(minval(z_curr(1:nreal)), c_float)
          comp_pct(1, out_idx)   = real(100.0d0 * dble(j) / dble(max(1, nreal)), c_float)
          comp_dt(1, out_idx)    = real(dt, c_float)
          comp_maxres(1, out_idx)  = real(volume_residual, c_float)
          comp_maxcorr(1, out_idx) = real(vol_err_step, c_float)
        end if
      end do

      do i = 1, nreal
#ifdef RAS_WITH_SEDIMENT
        call cell_vol_area_2d(i, ve_info, ve_vals, cell_surf(i), cell_min_z(i), z_curr(i) - dz_bed_cell(i), a_w, v_c)
#else
        call cell_vol_area_2d(i, ve_info, ve_vals, cell_surf(i), cell_min_z(i), z_curr(i), a_w, v_c)
#endif
        vol_end = vol_end + a_w
      end do

      total_start = total_start + vol_start
      total_end = total_end + vol_end
      total_in = total_in + flux_in
      total_out = total_out + flux_out
      total_displacement = total_displacement + bed_displacement
      max_ws_err = max(max_ws_err, area_max_err)

      ! Write 2D area HDF5 outputs
      p2d = 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/2D Flow Areas/'//trim(adjustl(a2d_names(ia_idx)))
      do gate_idx = 1, gate_count
        call write_gate_results(gates(gate_idx))
        if (err_flag /= 0) then
          if (ios_bco == 0) close(iu_bco)
          return
        end if
      end do
      if (allocated(gates)) deallocate(gates)
      rc = h5_ensure_grp(fid, trim(p2d)//'/Computations')
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Water Surface', out_idx, ntot_cells, out_ws)
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Face Velocity', out_idx, nfaces, out_fv)
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Computations/Outer Iteration Number', out_idx, 1, comp_outer)
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Computations/Inner Iteration Number', out_idx, 1, comp_inner)
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Computations/Total Iteration Number', out_idx, 1, comp_tot)
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Computations/Volume', out_idx, 1, comp_vol)
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Computations/Volume Error', out_idx, 1, comp_verr)
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Computations/Max Face Velocity', out_idx, 1, comp_maxv)
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Computations/Max Water Surface', out_idx, 1, comp_maxw)
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Computations/Min Water Surface', out_idx, 1, comp_minw)
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Computations/Percent Active Cells', out_idx, 1, comp_pct)
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Computations/Time Step', out_idx, 1, comp_dt)
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Computations/Inner Max Volume Residual', out_idx, 1, comp_maxres)
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Computations/Outer Max Water Surface Correction', out_idx, 1, comp_maxcorr)

      p2d = 'Results/Unsteady/Output/Output Blocks/Base Output/Summary Output/2D Flow Areas/'//trim(adjustl(a2d_names(ia_idx)))
      rc = h5_ensure_grp(fid, trim(p2d))
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Maximum Water Surface', 2, ntot_cells, ws_max)
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Minimum Water Surface', 2, ntot_cells, ws_min)
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Maximum Face Velocity', 2, nfaces, fv_max)
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Minimum Face Velocity', 2, nfaces, fv_min)
      rc = h5_write_i32_1d(fid, trim(p2d)//'/Cell Last Iteration', ntot_cells, cell_last_it)
      rc = h5_write_i32_1d(fid, trim(p2d)//'/Cell Cumulative Iteration', ntot_cells, cell_cum_it)
      rc = h5_write_f32_2d(fid, trim(p2d)//'/Cell Maximum Water Surface Error', 2, ntot_cells, cell_max_err)

#ifdef RAS_WITH_SEDIMENT
      call sed_2d_write_hdf5(fid, sed2d, params, out_idx, out_time(1:out_idx), &
                             out_ts19(1:out_idx), out_ts22(1:out_idx), merge(iu_bco, 0, ios_bco == 0))
#endif

      ! Write .ic.oNN for last area
      open(newunit=iu_ic, file=trim(ic_path), status='replace', action='write', iostat=ios_ic)
      if (ios_ic == 0) then
        write(iu_ic, '(A)') 'Initial Conditions Output File 2D'
        write(iu_ic, '(A,I8,A,I8)') 'NCELLS=', nreal, ' NFACES=', nfaces
        do i = 1, min(nreal, 5000)
          write(iu_ic, '(I8,F14.4)') i, z_curr(i)
        end do
        close(iu_ic)
      end if

      if (allocated(path_nodes)) deallocate(path_nodes, node_inverse, polygon_area, face_offset, advected_face, advected_node)
      deallocate(cell_depth)
      if (allocated(cell_info)) deallocate(cell_info, cell_faces, ends, xy)
      if (allocated(face_vel)) deallocate(face_vel, vertex_vel, vertex_weight)
      if (allocated(tangent_faces)) deallocate(tangent_faces, tangent_weights)
      deallocate(cell_xy, cell_min_z, cell_surf, cell_mann, ve_info, ve_vals, f_cells, fa_info, fa_vals)
      deallocate(f_area_wet, z_half)
      if (allocated(normal_slope)) deallocate(normal_slope)
      if (allocated(face_crest)) deallocate(face_crest, grad_rhs, grad_z)
      deallocate(f_nlen, f_minz, f_dist, is_internal, face_bc_line, bc_fraction, bcl_use_tw_dist, bcl_has_face_frac)
      deallocate(last_normal_stage, bc_face_q, bc_flow_area, slot_LR, slot_RL)
      deallocate(is_internal_i32, face_cf_buf, face_qf_buf, face_act_buf, act_flag_i32)
      deallocate(bcl_f_start, bcl_f_cnt, bcl_f_idx, act_flag, act_list, pcg_dinv, pcg_r, pcg_z, pcg_p, pcg_v)
      deallocate(grad_invm)
      deallocate(vel_invm, cell_uc, cell_vc, grad_u, grad_v, visc_acc, u_elm_rhs, u_face_t, u_face_iter)
      deallocate(csr_ia, csr_ja, csr_diag, csr_a, rhs, dz_vec)
      deallocate(z_curr, z_prev, z_iter, vol_prev, u_face, q_face, ws_max, ws_min, fv_max, fv_min)
#ifdef RAS_WITH_SEDIMENT
      deallocate(bc_line_q, dz_bed_cell, cell_vol, cell_area_wet, cell_eff_minz, f_cells_1b)
      if (allocated(sed_flow)) deallocate(sed_flow, sed_area, sed_bc_flow, bed_volume_change)
#endif
      deallocate(cell_max_err, cell_last_it, cell_cum_it, last_correction, out_ws, out_fv)
      deallocate(comp_outer, comp_inner, comp_tot, comp_vol, comp_verr, comp_maxv, comp_maxw, comp_minw)
      deallocate(comp_pct, comp_dt, comp_maxres, comp_maxcorr)
    end do

    vol_start = total_start; vol_end = total_end
    flux_in = total_in; flux_out = total_out
    err_vol = (vol_end - vol_start) + total_displacement - (flux_in - flux_out)
    err_pct = 100.0d0 * err_vol / max(1.0d-6, vol_start + abs(flux_in))
    call cpu_time(t_end_cpu)

    if (ios_bco == 0) then
      write(iu_bco, '(A,F12.4)') '  2D Flux In   : ', flux_in / params%vol_div
      write(iu_bco, '(A,F12.4)') '  2D Flux Out  : ', flux_out / params%vol_div
      write(iu_bco, '(A,F12.4)') '  2D Vol Start : ', vol_start / params%vol_div
      write(iu_bco, '(A,F12.4)') '  2D Vol End   : ', vol_end / params%vol_div
      write(iu_bco, '(A,F12.4)') '  2D Error (%) : ', err_pct
      close(iu_bco)
    end if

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
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary', 'Maximum WSEL Error', max_ws_err)
    rc = h5_set_str(fid, 'Results/Unsteady/Summary', 'Run Time Window', trim(params%start_str)//' to '//trim(params%end_str))
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary', 'Computation Time Total', max(0.01d0, t_end_cpu - t_start_cpu))
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary', 'Computation Time DSS', 0.0d0)
    rc = h5_set_i32(fid, 'Results/Unsteady/Summary', 'Maximum number of cores', win32_par_get_threads())

    rc = h5_ensure_grp(fid, 'Results/Unsteady/Summary/Volume Accounting')
    rc = h5_set_str(fid, 'Results/Unsteady/Summary/Volume Accounting', 'Vol Accounting in', &
                    merge('1000 m^3  ', 'Acre Feet ', params%is_si))
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting', 'Total Boundary Flux of Water In', flux_in/params%vol_div)
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting', 'Total Boundary Flux of Water Out', flux_out/params%vol_div)
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting', 'Volume Starting', vol_start/params%vol_div)
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting', 'Volume Ending', vol_end/params%vol_div)
#ifdef RAS_WITH_SEDIMENT
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting', 'Total Sediment Bed Change', total_displacement/params%vol_div)
#endif
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting', 'Error', err_vol/params%vol_div)
    rc = h5_set_f64(fid, 'Results/Unsteady/Summary/Volume Accounting', 'Error Percent', err_pct)

  contains
#ifdef RAS_WITH_SEDIMENT
    subroutine reset_sediment_interval()
      sed_steps = 0
      sed_dt = 0.0d0
      sed_flow = 0.0d0
      sed_area = 0.0d0
      sed_bc_flow = 0.0d0
    end subroutine reset_sediment_interval

    subroutine advance_sediment(stage_index)
      integer, intent(in) :: stage_index
      integer :: cell, first, last, edge
      logical :: finish_interval, update_bed, update_gradation
      real(real64) :: new_volume, volume_slope, shift, surface, face_depth(nfaces), concentration_scale
      real(real64) :: storage_area(nreal), displaced, wall_perimeter, wall_roughness

      ! Integrate the face discharges and areas over the same elapsed time.
      ! Mapping snapshots may fall between sediment updates.
      sed_steps = sed_steps + 1
      sed_dt = sed_dt + dt
      sed_flow = sed_flow + q_face * dt
      sed_area = sed_area + f_area_wet * dt
      sed_bc_flow = sed_bc_flow + bc_line_q * dt
      finish_interval = step == n_steps .or. step == 0 .or. any(step == warm_start)
      if (step > 0) then
        finish_interval = finish_interval .or. modulo(t_curr + 1.0d-7, sed_period) < dt
      end if
      if (sed_steps < sed_cfg%sed_ts_mult .and. .not. finish_interval .and. .not. sed_cfg%capacity_only) return

      sed_flow = sed_flow / sed_dt
      sed_area = sed_area / sed_dt
      sed_bc_flow = sed_bc_flow / sed_dt
      do edge = 1, nfaces
        ! A wall can be partly submerged even at zero normal discharge.
        ! Weight its normal constraint at the same stage as the other faces.
        if (.not. is_internal(edge) .and. face_bc_line(edge) <= 0) then
          cell = f_cells_1b(1,edge)
          if (cell < 1 .or. cell > nreal) cell = f_cells_1b(2,edge)
          if (cell >= 1 .and. cell <= nreal) then
            call face_props_2d(edge, fa_info, fa_vals, f_nlen(3,edge), dble(a2d_mann(ia_idx)), &
                               z_half(cell), f_area_wet(edge), wall_perimeter, wall_roughness)
          end if
        end if
        first = fa_info(1,edge)+1
        last = first+fa_info(2,edge)-1
        face_depth(edge) = sediment_face_depth(fa_vals(:,first:last), f_nlen(3,edge), f_area_wet(edge))
      end do
      do cell = 1, nreal
        call cell_vol_area_2d(cell, ve_info, ve_vals, cell_surf(cell), cell_min_z(cell), &
                              z_curr(cell) - dz_bed_cell(cell), cell_vol(cell), storage_area(cell), cell_area_wet(cell))
      end do
      update_gradation = stage_index >= 2 .and. sed_cfg%sort_bed
      update_bed = stage_index == 3 .and. sed_cfg%move_bed
      call sed_2d_step(sed2d, sed_cfg, params, ntot_cells, nreal, nfaces, f_cells_1b, &
                       nbc_lines, bcl_names, face_bc_line, sed_bc_flow, &
                       cell_vol, cell_area_wet, cell_surf, cell_mann, &
                       sed_area, f_dist, sed_flow, u_face, f_nlen, f_area_wet, face_depth, sed_dt, t_curr, &
                       update_gradation, update_bed, bed_volume_change)
      call reset_sediment_interval()
      if (.not. update_bed) return

      ! The hydraulic step has already solved for stage. Account for the
      ! storage displaced by the moving bed at that same stage.
      do cell = 1, nreal
        if (bed_volume_change(cell) == 0.0d0) cycle
        first = ve_info(1,cell) + 1
        last = first + ve_info(2,cell) - 1
        surface = cell_surf(cell)
        if (surface <= 0.0d0) surface = cell_area_wet(cell)
        displaced = hydraulic_bed_volume(bed_volume_change(cell), storage_area(cell), cell_area_wet(cell))
        call shift_wet_bed(ve_vals(:,first:last), sed2d%hydraulic_dz(first:last), &
                           z_curr(cell)-dz_bed_cell(cell), surface, displaced, shift)
        dz_bed_cell(cell) = dz_bed_cell(cell) + shift
        sed2d%dz_cell(cell) = sed2d%dz_cell(cell) + displaced/surface
        sed2d%subcell_dz(cell) = sed2d%subcell_dz(cell) + bed_volume_change(cell)/surface
        cell_eff_minz(cell) = cell_min_z(cell) + dz_bed_cell(cell)
        z_curr(cell) = max(cell_eff_minz(cell), z_curr(cell))
        call cell_vol_area_2d(cell, ve_info, ve_vals, cell_surf(cell), cell_min_z(cell), &
                              z_curr(cell) - dz_bed_cell(cell), new_volume, volume_slope)
        bed_displacement = bed_displacement + (cell_vol(cell) - new_volume)
        if (new_volume > 0.0d0) then
          concentration_scale = cell_vol(cell) / new_volume
          sed2d%conc_cls_kgm3(:,cell) = sed2d%conc_cls_kgm3(:,cell) * concentration_scale
          sed2d%conc_tot_mgl(cell) = sed2d%conc_tot_mgl(cell) * concentration_scale
          sed2d%conc_susp_mgl(cell) = sed2d%conc_susp_mgl(cell) * concentration_scale
        end if
      end do
    end subroutine advance_sediment
#endif
    ! Resolve the two centerline endpoints against the mesh polygons. Gate
    ! openings can occupy different cells even when operated as one group.
    integer function containing_cell(point) result(cell)
      real(real64), intent(in) :: point(2)
      real(real64) :: a(2), b(2), crossing
      logical :: inside
      integer :: entry, edge, first
      do cell = 1, nreal
        first = cell_info(1,cell) + 1
        inside = .false.
        do entry = first, first + cell_info(2,cell) - 1
          edge = cell_faces(1,entry) + 1
          a = xy(:,ends(1,edge)) - point
          b = xy(:,ends(2,edge)) - point
          if ((a(2) > 0.0d0) .eqv. (b(2) > 0.0d0)) cycle
          crossing = (a(1)*b(2) - b(1)*a(2)) / (b(2)-a(2))
          if (crossing > 0.0d0) inside = .not. inside
        end do
        if (inside) return
      end do
      cell = 0
    end function containing_cell

    subroutine load_internal_gates()
      character(len=*), parameter :: groups = 'Geometry/Structures/Gate Groups/'
      character(len=*), parameter :: openings = groups//'Openings/'
      integer(int32) :: ns, ng, no, np, count_read, width_cols, rank
      integer :: st, group, opening, link, first, last, bc, local_group
      integer(int32), allocatable :: parent(:), group_id(:), structure(:), methods(:), counts(:), info(:,:)
      character(len=32), allocatable :: connections(:), names(:)
      character(len=16), allocatable :: upstream(:), downstream(:)
      real(c_float), allocatable :: prop(:,:)
      real(real64), allocatable :: points(:,:)

      rc = h5_dims(fid, groups//'Attributes', rank, ng, width_cols)
      if (rc /= 0 .or. ng <= 0) return
      rc = h5_dims(fid, 'Geometry/Structures/Attributes', rank, ns, width_cols)
      if (rc /= 0 .or. ns <= 0) return
      rc = h5_dims(fid, openings//'Attributes', rank, no, width_cols)
      if (rc /= 0 .or. no <= 0) goto 900
      allocate(connections(ns), upstream(ns), downstream(ns), parent(no), group_id(no))
      rc = un_h5_gate_locations(fid, ns, no, connections, upstream, downstream, parent, group_id)
      if (rc /= 0) goto 900
      if (.not. any(upstream == a2d_names(ia_idx) .and. downstream == a2d_names(ia_idx))) return
      allocate(gates(ng), names(ng), structure(ng), methods(ng), counts(ng), prop(ng,9))
      rc = un_h5_read_gate_groups(fid, ng, count_read, structure, names, counts, methods, &
           prop(:,1),prop(:,2),prop(:,3),prop(:,4),prop(:,5),prop(:,6),prop(:,7),prop(:,8),prop(:,9))
      if (rc /= 0 .or. count_read /= ng) goto 900
      rc = h5_dims(fid, openings//'Centerline Info', rank, d0, width_cols)
      if (rc /= 0 .or. d0 /= no .or. width_cols /= 4) goto 900
      allocate(info(4,no))
      rc = h5_read_i32(fid, openings//'Centerline Info', info, size(info))
      if (rc /= size(info)) goto 900
      rc = h5_dims(fid, openings//'Centerline Points', rank, np, width_cols)
      if (rc /= 0 .or. np <= 0 .or. width_cols /= 2) goto 900
      allocate(points(2,np))
      rc = h5_read_f64(fid, openings//'Centerline Points', points, size(points))
      if (rc /= size(points)) goto 900
      if (.not. mesh_loaded) goto 900
      do group = 1, ng
        st = structure(group)
        if (st < 1 .or. st > ns) goto 900
        if (upstream(st) /= a2d_names(ia_idx) .or. downstream(st) /= a2d_names(ia_idx)) cycle
        do bc = 1, nbc
          if (bcs(bc)%kind /= BC_GATE_TS) cycle
          if (.not. str_ieq(bcs(bc)%bcline, names(group))) cycle
          if (str_ieq(bcs(bc)%river, connections(st))) exit
        end do
        if (bc > nbc) then
          if (any(bcs(1:nbc)%kind == BC_GATE_TS .and. bcs(1:nbc)%river == connections(st))) goto 900
          cycle
        end if
        if (counts(group) < 1 .or. counts(group) > no) goto 900
        if (prop(group,1) <= 0 .or. prop(group,2) <= 0) goto 900
        local_group = count(structure(:group) == st)
        gate_count = gate_count + 1
        associate (item => gates(gate_count))
          item%connection = connections(st)
          item%gate = gate_grp_t(str_idx=st, name=names(group), openings=1, method=methods(group), &
               width=prop(group,1), height=prop(group,2), invert=prop(group,3), sluice_cd=prop(group,4), &
               radial_cd=prop(group,5), orif_cd=prop(group,6), weir_cd=prop(group,7), &
               open_exp=prop(group,8), head_exp=prop(group,9), bc_idx=bc)
          allocate(item%head(counts(group)), item%tail(counts(group)), item%history(6,n_out))
          link = 0
          do opening = 1, no
            if (parent(opening) /= st) cycle
            if (any(parent == st .and. group_id == 1)) then
              if (group_id(opening) /= local_group) cycle
            else
              if (group_id(opening) /= group) cycle
            end if
            first = info(1,opening) + 1
            if (first < 1 .or. info(2,opening) < 2 .or. info(2,opening) > np-first+1) goto 900
            last = first + info(2,opening) - 1
            link = link + 1
            if (link > counts(group)) goto 900
            item%head(link) = containing_cell(points(:,first))
            item%tail(link) = containing_cell(points(:,last))
            if (min(item%head(link), item%tail(link)) < 1 .or. item%head(link) == item%tail(link)) goto 900
          end do
          if (link /= counts(group)) goto 900
        end associate
      end do
      return
900   err_flag = -2
      write(*,'(A)') 'INVALID_2D_GATE_GEOMETRY='//trim(a2d_names(ia_idx))
    end subroutine load_internal_gates

    subroutine add_gate_exchange(item)
      type(internal_gate_t), intent(in) :: item
      integer :: link, head, tail, donor
      real(real64) :: q, q_plus, derivative, hu, hd, opening, bed
      real(real64), parameter :: increment = 1.0d-5
      opening = item%gate%ctrl_open
      do link = 1, size(item%head)
        head = item%head(link)
        tail = item%tail(link)
        hu = z_iter(head)
        hd = z_iter(tail)
        q = gate_flow_sub(hu, hd, item%gate, opening, g)
        if (q == 0.0d0) cycle
        donor = merge(head, tail, q > 0.0d0)
        bed = cell_min_z(donor)
#ifdef RAS_WITH_SEDIMENT
        bed = cell_eff_minz(donor)
#endif
        if (z_iter(donor) <= bed) cycle
        gate_flow_active = .true.
        ! Keep PCG symmetric. Linearize the donor on the diagonal, then
        ! recompute both sides of the rating at the next outer iteration.
        q_plus = gate_flow_sub(max(hu,hd) + increment, min(hu,hd), item%gate, opening, g)
        derivative = max(0.0d0, (q_plus - abs(q)) / increment)
        csr_a(csr_diag(donor)) = csr_a(csr_diag(donor)) + derivative
        rhs(head) = rhs(head) - q
        rhs(tail) = rhs(tail) + q
        act_flag(head) = .true.
        act_flag(tail) = .true.
      end do
    end subroutine add_gate_exchange

    subroutine record_gate_flows(frame, seconds)
      integer, intent(in) :: frame
      real(real64), intent(in) :: seconds
      integer :: group, link, n
      real(real64) :: hu, hd, opening, flow, wet_area, submergence, depth, tail_depth
      do group = 1, gate_count
        associate (item => gates(group), gate => gates(group)%gate)
          opening = max(0.d0, min(gate%height, eval_ts(bcs(gate%bc_idx), seconds)))
          n = size(item%head)
          flow = 0.d0
          wet_area = 0.d0
          submergence = 0.d0
          do link = 1, n
            hu = z_curr(item%head(link))
            hd = z_curr(item%tail(link))
            flow = flow + gate_flow_sub(hu, hd, gate, opening, g)
            depth = max(0.d0, max(hu,hd) - gate%invert)
            tail_depth = max(0.d0, min(hu,hd) - gate%invert)
            wet_area = wet_area + gate%width * min(depth, opening)
            if (depth > 0.d0) submergence = submergence + tail_depth/depth
          end do
          hu = sum(z_curr(item%head)) / n
          hd = sum(z_curr(item%tail)) / n
          item%history(:,frame) = real([flow,opening,hu,hd,wet_area/n,submergence/n], c_float)
        end associate
      end do
    end subroutine record_gate_flows

    subroutine write_gate_results(item)
      type(internal_gate_t), intent(in) :: item
      character(len=512) :: path
      path = trim(p2d)//'/2D Hyd Conn/'//trim(item%connection)//'/Gate Groups'
      rc = h5_ensure_grp(fid, trim(path))
      if (rc == 0) rc = h5_write_f32_2d(fid, trim(path)//'/'//trim(item%gate%name), out_idx, 6, item%history)
      if (rc /= 0) err_flag = -3
    end subroutine write_gate_results

    subroutine read_flow_coverage(line, n)
      integer, intent(in) :: line, n
      integer(c_int32_t) :: ids(n), status
      real(real64) :: fractions(n)
      integer :: index, edge

      status = un_h5_read_flow_faces(fid, trim(adjustl(a2d_names(ia_idx))), &
               int(len_trim(adjustl(a2d_names(ia_idx))), c_int32_t), trim(adjustl(bcl_names(line))), &
               int(len_trim(adjustl(bcl_names(line))), c_int32_t), n, ids, fractions)
      if (status == 0) return
      if (status < 0) error stop 'Invalid boundary face coverage array length'
      if (.not. all(fractions >= 0.d0 .and. fractions <= 1.d0) .or. sum(fractions) <= 0.d0) &
        error stop 'Invalid boundary face coverage values'
      ! Fractions follow External Faces, not the solver adjacency sorted by face id.
      if (status == 1) then
        if (count(ef_bcid(1:nef) == line-1) /= n) error stop 'Boundary face count does not match geometry'
        ids = pack(ef_fidx(1:nef), ef_bcid(1:nef) == line-1)
      end if
      where (face_bc_line == line) bc_fraction = -1.d0
      do index = 1, n
        if (ids(index) < 0 .or. ids(index) >= nfaces) error stop 'Boundary face outside mesh'
        edge = ids(index) + 1
        if (face_bc_line(edge) /= line .or. bc_fraction(edge) >= 0.d0) &
          error stop 'Boundary face indexes do not match geometry'
        bc_fraction(edge) = fractions(index)
      end do
      bcl_has_face_frac(line) = .true.
    end subroutine read_flow_coverage

    real(real64) function boundary_conveyance(edge, area, perimeter, radius, roughness) result(conveyance)
      integer, intent(in) :: edge
      real(real64), intent(in) :: area, perimeter, radius, roughness
      real(real64) :: hydraulic_radius
      hydraulic_radius = merge(radius,area/perimeter,equation == 1 .or. bcl_has_face_frac(face_bc_line(edge)))
      conveyance = bc_fraction(edge)*(phi_u / max(1.0d-4,roughness))*area*hydraulic_radius**(2.0d0/3.0d0)
    end function boundary_conveyance

    real(real64) function boundary_discharge(line, stage, slope) result(discharge)
      integer, intent(in) :: line
      real(real64), intent(in) :: stage, slope
      integer :: item, edge
      real(real64) :: area, perimeter, roughness, radius
      discharge = 0.d0
      do item = bcl_f_start(line), bcl_f_start(line) + bcl_f_cnt(line) - 1
        edge = bcl_f_idx(item)
        call face_props_2d(edge, fa_info, fa_vals, f_nlen(3,edge), dble(a2d_mann(ia_idx)), &
                           stage, area, perimeter, roughness, radius)
        if (area <= 1.d-10 .or. perimeter <= 1.d-10) cycle
        discharge = discharge + boundary_conveyance(edge, area, perimeter, radius, roughness) * sqrt(slope)
      end do
    end function boundary_discharge

    subroutine normal_stage(line, bottom, flow, slope, level)
      integer, intent(in) :: line
      real(real64), intent(in) :: bottom, flow, slope
      real(real64), intent(out) :: level
      integer :: iteration
      real(real64) :: lo, hi, qlo, qhi, q, increment, previous, tolerance
      ! Observed for flow hydrographs without tailwater feedback. This
      ! residual controls reuse of the distribution stage only. The caller
      ! normalizes the face conveyances to the entire prescribed inflow.
      real(real64), parameter :: relative_flow_tolerance = 1.d-3
      real(real64), parameter :: initial_bracket_m = 0.03d0

      tolerance = flow * relative_flow_tolerance
      previous = max(bottom,last_normal_stage(line))
      q = boundary_discharge(line, previous, slope)
      level = previous
      if (abs(q-flow) <= tolerance) return
      if (q > flow) then
        hi = previous
        qhi = q
        ! For a falling hydrograph first predict the depth correction
        ! from a local quadratic rating, then verify the actual table.
        lo = previous - 0.5d0*(previous-bottom)*(1.d0-flow/q)
        qlo = boundary_discharge(line, lo, slope)
        level = lo
        if (abs(qlo-flow) <= tolerance) return
        if (qlo > flow) then
          hi = lo
          qhi = qlo
          lo = bottom
          qlo = 0.d0
        end if
      else
        lo = previous
        qlo = q
        ! Grow a bracket in physical units, allowing larger steps as
        ! the prescribed flow rises. The previous level is its lower end.
        increment = merge(initial_bracket_m, initial_bracket_m/0.3048d0, params%is_si)
        if (q > 0.d0) increment = increment + (previous-bottom)*min(1.d0,flow/q-1.d0)
        do iteration = 1, 24
          hi = lo+increment
          qhi = boundary_discharge(line, hi, slope)
          if (qhi >= flow) exit
          increment = 2.d0*increment
        end do
      end if
      ! Use false position inside the bracket. Bisect to avoid slow
      ! endpoint convergence on steep or partially wetted sections.
      do iteration = 1, 48
        level = 0.5d0*(lo+hi)
        if (iteration <= 8 .and. qhi > flow .and. qlo > 0.d0) then
          level = lo + (hi-lo)*((flow-qlo)/(qhi-qlo))
        end if
        q = boundary_discharge(line, level, slope)
        if (abs(q-flow) <= tolerance) exit
        if (q < flow) then
          lo = level
          qlo = q
        else
          hi = level
          qhi = q
        end if
      end do
    end subroutine normal_stage

    subroutine stage_flux(edge, cell, ghost, level, boundary, area, conductance, discharge)
      ! Positive discharge leaves the real cell. The ELM velocity is stored
      ! in the mesh normal direction, which may point into the domain.
      integer, intent(in) :: edge, cell, ghost
      real(real64), intent(in) :: level, boundary
      real(real64), intent(out) :: area, conductance, discharge
      real(real64) :: radius, perimeter, roughness, speed, drag, outward, spacing, face_stage, old_head
      area = 0.0d0
      discharge = 0.0d0
      conductance = 0.0d0
      face_stage = merge(z_prev(cell), 0.5d0*(level+z_prev(cell)), equation == 0)
      ! A prescribed stage fixes the wetted boundary section, including
      ! during reversal. Allow outflow if the prescribed stage is below bed.
      if (equation <= 1 .and. boundary > f_minz(edge)) face_stage = boundary
      if (face_stage >= boundary .and. face_stage <= cell_min_z(cell) + 1.0d-5) return
      call face_props_2d(edge, fa_info, fa_vals, f_nlen(3,edge), dble(a2d_mann(ia_idx)), &
                         max(face_stage,boundary), area, perimeter, roughness, radius)
      if (area <= 1.0d-9) return
      if (equation == 2) radius = area / max(1.0d-4, perimeter)
      spacing = f_dist(edge)
      if (equation == 0) then
        ! Evaluate the slope at time n and weight the two head differences
        ! consistently when the prescribed water level varies with time.
        old_head = z_prev(cell) - z_prev(ghost)
        conductance = (phi_u / roughness) * area * radius**(2.d0/3.d0) / &
                      sqrt(max(1.0d-5 * spacing, abs(old_head) * spacing))
        discharge = conductance * ((1.d0-theta_2d)*old_head + theta_2d*(level-boundary))
        conductance = theta_2d * conductance
      else
        speed = hypot(u_face_iter(edge), u_face_t(edge))
        drag = g * roughness**2 * speed / max(1.0d-6, phi_u**2 * radius**1.3333333d0)
        outward = merge(u_elm_rhs(edge), -u_elm_rhs(edge), f_cells(1,edge)+1 == cell)
        conductance = area * dt * g * theta_2d / (spacing * (1.0d0 + dt * drag))
        discharge = area * outward / (1.0d0 + dt * drag) + conductance * (level - boundary)
      end if
    end subroutine stage_flux

    subroutine finish_diffusion_faces()
      ! The pressure term uses the new head difference, but the Manning
      ! denominator uses the full water surface gradient at the old time.
      integer :: edge, left, right, line, item, ghost
      real(real64) :: tangent, gradient(2), head, conveyance_over_distance

      normal_slope = 0.0d0
      do edge = 1, nfaces
        if (face_act_buf(edge) == 0) cycle
        left = f_cells(1,edge)+1
        right = f_cells(2,edge)+1
        normal_slope(edge) = (z_prev(left)-z_prev(right))/f_dist(edge)
      end do
      ! Dry and closed faces contribute zero. Preserve the stored normal
      ! orientation even when the ghost is the first cell of a stage face.
      do line = 1, nbc_lines
        if (line_bc(line)%kind /= BC_2D_STAGE) cycle
        do item = bcl_f_start(line), bcl_f_start(line)+bcl_f_cnt(line)-1
          edge = bcl_f_idx(item)
          left = f_cells(1,edge)+1
          right = f_cells(2,edge)+1
          ghost = max(left,right)
          if (min(left,right) < 1 .or. ghost > ntot_cells .or. ghost <= nreal) cycle
          if (z_prev(ghost) <= f_minz(edge)) cycle
          normal_slope(edge) = (z_prev(left)-z_prev(right))/f_dist(edge)
        end do
      end do
      do edge = 1, nfaces
        if (face_act_buf(edge) == 0) cycle
        left = f_cells(1,edge)+1
        right = f_cells(2,edge)+1
        if (mesh_loaded) then
          tangent = face_tangent(normal_slope, tangent_faces(:,:,edge), tangent_weights(:,:,edge))
        else
          gradient = 0.5d0*(grad_z(:,left)+grad_z(:,right))
          tangent = gradient(2)*f_nlen(1,edge)-gradient(1)*f_nlen(2,edge)
        end if
        head = z_prev(left)-z_prev(right)
        conveyance_over_distance = face_cf_buf(edge)
        call diffusion_flux(conveyance_over_distance, normal_slope(edge), tangent, head, theta_2d, &
                            face_cf_buf(edge), face_qf_buf(edge))
      end do
    end subroutine finish_diffusion_faces

    subroutine prepare_face_geometry()
      ! The hydraulic table holds storage data. Pressure gradients and the
      ! Perot velocity reconstruction use the straight-sided cell polygon.
      integer :: cell, item, edge, endpoint, point
      real(real64) :: a(2), b(2), moment(2), midpoint(2), cross, twice_area, spacing
      real(real64) :: nx, ny, weight, aa, ab, bb, determinant
      real(real64), allocatable :: centroid(:,:)

      allocate(centroid(2,nreal))
      if (trace_mesh) allocate(polygon_area(nreal), face_offset(2,nfaces))
      do cell = 1, nreal
        ! Translate first to avoid cancellation for projected map coordinates.
        moment = 0.0d0
        twice_area = 0.0d0
        do item = cell_info(1,cell)+1, cell_info(1,cell)+cell_info(2,cell)
          edge = cell_faces(1,item)+1
          a = xy(:,ends(1,edge))-cell_xy(:,cell)
          b = xy(:,ends(2,edge))-cell_xy(:,cell)
          cross = (a(1)*b(2)-a(2)*b(1))*merge(1,-1,f_cells(1,edge)+1==cell)
          twice_area = twice_area+cross
          moment = moment+(a+b)*cross
        end do
        centroid(:,cell) = cell_xy(:,cell)
        if (trace_mesh) polygon_area(cell) = cell_surf(cell)
        if (abs(twice_area) <= 1.0d-12*cell_surf(cell)) cycle
        centroid(:,cell) = centroid(:,cell)+moment/(3.0d0*twice_area)
        if (trace_mesh) polygon_area(cell) = 0.5d0*abs(twice_area)
      end do

      do edge = 1, nfaces
        if (is_internal(edge)) then
          spacing = abs(dot_product(centroid(:,f_cells(2,edge)+1)-centroid(:,f_cells(1,edge)+1),f_nlen(1:2,edge)))
        else
          ! Prescribed stage is located at the boundary face midpoint.
          cell = f_cells(1,edge)+1
          if (cell < 1 .or. cell > nreal) cell = f_cells(2,edge)+1
          if (cell < 1 .or. cell > nreal) cycle
          midpoint = 0.5d0*(xy(:,ends(1,edge))+xy(:,ends(2,edge)))
          spacing = abs(dot_product(midpoint-centroid(:,cell),f_nlen(1:2,edge)))
        end if
        if (spacing > 1.0d-9) f_dist(edge) = spacing
      end do
      if (.not. trace_mesh) return
      allocate(path_nodes(2,nvertices), node_inverse(3,nvertices), advected_face(2,nfaces), advected_node(2,nvertices))
      node_inverse = 0.0d0
      face_offset = 0.0d0
      do edge = 1, nfaces
        midpoint = 0.5d0*(xy(:,ends(1,edge))+xy(:,ends(2,edge)))
        weight = 1.0d0/max(1.0d-9,f_nlen(3,edge))
        nx = f_nlen(1,edge)
        ny = f_nlen(2,edge)
        do endpoint = 1, 2
          point = ends(endpoint,edge)
          node_inverse(:,point) = node_inverse(:,point)+weight*[nx*nx,nx*ny,ny*ny]
          cell = f_cells(endpoint,edge)+1
          if (cell < 1 .or. cell > nreal) cycle
          face_offset(endpoint,edge) = abs(dot_product(midpoint-centroid(:,cell),f_nlen(1:2,edge)))
        end do
      end do
      ! Invert the two-component least-squares fit once per vertex. Keep
      ! only the resolved normal component on a rank-one stencil.
      do point = 1, nvertices
        aa = node_inverse(1,point)
        ab = node_inverse(2,point)
        bb = node_inverse(3,point)
        determinant = aa*bb-ab*ab
        if (determinant > 1.0d-12*(aa+bb)**2) then
          node_inverse(:,point) = [bb,-ab,aa]/determinant
        else
          node_inverse(:,point) = [1.0d0,0.0d0,1.0d0]*vertex_weight(point)
        end if
      end do
    end subroutine prepare_face_geometry

    subroutine reconstruct_elm_velocity()
      integer :: edge, cell, part
      real(real64) :: weight, normal(2)
      call update_tangent_velocity()
      grad_u = 0.0d0
      grad_v = 0.0d0
      cell_uc = 0.0d0
      cell_vc = 0.0d0
      do edge = 1, nfaces
        normal = f_nlen(1:2,edge)
        face_vel(:,edge) = u_face(edge)*normal + u_face_t(edge)*[-normal(2),normal(1)]
        if (turbulence == 0) cycle
        do part = 1, 2
          cell = f_cells(part,edge)+1
          if (cell < 1 .or. cell > nreal) cycle
          ! Perot reconstruction and Gauss velocity gradient at time n.
          weight = face_offset(part,edge)*f_nlen(3,edge)*u_face(edge)/polygon_area(cell)
          cell_uc(cell) = cell_uc(cell)+weight*normal(1)
          cell_vc(cell) = cell_vc(cell)+weight*normal(2)
          weight = merge(1.0d0,-1.0d0,part==1)*f_nlen(3,edge)/polygon_area(cell)
          grad_u(:,cell) = grad_u(:,cell)+weight*normal*face_vel(1,edge)
          grad_v(:,cell) = grad_v(:,cell)+weight*normal*face_vel(2,edge)
        end do
      end do
    end subroutine reconstruct_elm_velocity

    subroutine update_tangent_velocity()
      integer :: edge
      do edge = 1, nfaces
        u_face_t(edge) = face_tangent(u_face_iter, tangent_faces(:,:,edge), tangent_weights(:,:,edge))
      end do
    end subroutine update_tangent_velocity

    subroutine prepare_elm_transport()
      ! Interpolate the explicit conservative mixing acceleration along the
      ! same characteristic as the old velocity. Stage faces carry velocity only.
      integer :: edge, left, right, part, point
      real(real64) :: weight, depth
      advected_face = face_vel
      vertex_vel = 0.0d0
      advected_node = 0.0d0
      do edge = 1, nfaces
        if (is_internal(edge) .and. turbulence == 2) then
          left = f_cells(1,edge)+1
          right = f_cells(2,edge)+1
          weight = min(1.0d0,face_offset(1,edge)/f_dist(edge))
          depth = weight*cell_depth(left)+(1.0d0-weight)*cell_depth(right)
          if (depth > 1.0d-6) then
            advected_face(:,edge) = face_vel(:,edge) + dt*(weight*visc_acc(:,left)+ &
                                    (1.0d0-weight)*visc_acc(:,right))/depth
          end if
        end if
        weight = 1.0d0/max(1.0d-9,f_nlen(3,edge))
        do part = 1, 2
          point = ends(part,edge)
          vertex_vel(:,point) = vertex_vel(:,point)+weight*face_vel(:,edge)
          advected_node(:,point) = advected_node(:,point)+weight*advected_face(:,edge)
        end do
      end do
      do point = 1, nvertices
        vertex_vel(:,point) = vertex_vel(:,point)*vertex_weight(point)
        advected_node(:,point) = advected_node(:,point)*vertex_weight(point)
      end do
    end subroutine prepare_elm_transport

    subroutine update_momentum_rhs()
      integer :: edge, left, right, upstream, part, point
      real(real64) :: nx, ny, spacing, weight, departure, mixing
      if (trace_mesh) then
        ! Recompute the characteristic after each nonlinear velocity update.
        path_nodes = 0.0d0
        do edge = 1, nfaces
          weight = u_face_iter(edge)/max(1.0d-9,f_nlen(3,edge))
          do part = 1, 2
            point = ends(part,edge)
            path_nodes(:,point) = path_nodes(:,point)+weight*f_nlen(1:2,edge)
          end do
        end do
        do point = 1, nvertices
          path_nodes(:,point) = [dot_product(node_inverse(1:2,point),path_nodes(:,point)), &
                                 dot_product(node_inverse(2:3,point),path_nodes(:,point))]
        end do
      end if
      do edge = 1, nfaces
        left = f_cells(1,edge)+1
        right = f_cells(2,edge)+1
        spacing = f_dist(edge)
        if (.not. is_internal(edge)) then
          if (.not. trace_mesh) u_face_t(edge) = 0.0d0
          u_elm_rhs(edge) = u_face(edge)
          if (face_bc_line(edge) <= 0) cycle
          if (line_bc(face_bc_line(edge))%kind /= BC_2D_STAGE) cycle
          if (min(left,right) < 1 .or. max(left,right) > ntot_cells) cycle
          if (trace_mesh) u_elm_rhs(edge) = trace_elm_face(edge, dt, nreal, cell_info, cell_faces, &
                                         f_cells, ends, xy, f_nlen, face_vel, vertex_vel, path_nodes)
        else
          nx = f_nlen(1,edge)
          ny = f_nlen(2,edge)
          if (trace_mesh) then
            departure = trace_elm_face(edge, dt, nreal, cell_info, cell_faces, f_cells, ends, &
                                       xy, f_nlen, advected_face, advected_node, path_nodes)
          else
            u_face_t(edge) = 0.5d0*((cell_vc(left)+cell_vc(right))*nx-(cell_uc(left)+cell_uc(right))*ny)
            upstream = merge(left,right,u_face(edge)>=0.0d0)
            departure = swe_elm_advect_face(u_face(edge), u_face_t(edge), nx, ny, spacing, dt, &
                        cell_uc(left), cell_vc(left), cell_uc(right), cell_vc(right), &
                        grad_u(1,upstream), grad_u(2,upstream), grad_v(1,upstream), grad_v(2,upstream))
          end if
          mixing = 0.0d0
          if (.not. trace_mesh .or. turbulence == 1) then
            mixing = 0.5d0*dot_product(f_nlen(1:2,edge),visc_acc(:,left)+visc_acc(:,right))
          end if
          u_elm_rhs(edge) = departure+dt*(mixing+f_cor*u_face_t(edge))
        end if
        u_elm_rhs(edge) = u_elm_rhs(edge)+dt*g*(1.0d0-theta_2d)*(z_prev(left)-z_prev(right))/spacing
      end do
    end subroutine update_momentum_rhs

    subroutine load_mesh()
      ! Older work files may contain only the cell centers and normal vectors.
      ! Keep the local reconstruction for those meshes.
      integer :: nentries, edge, point, endpoint
      integer :: cell, adjacent_cells
      rc = h5_dims(fid, trim(p2d)//'/FacePoints Coordinate', ndims, nvertices, d1)
      if (rc /= 0 .or. nvertices <= 0 .or. d1 /= 2) return
      rc = h5_dims(fid, trim(p2d)//'/Cells Face and Orientation Values', ndims, nentries, d1)
      if (rc /= 0 .or. nentries <= 0 .or. d1 /= 2) return
      rc = h5_dims(fid, trim(p2d)//'/Cells Face and Orientation Info', ndims, d0, d1)
      if (rc /= 0 .or. d0 < nreal .or. d1 /= 2) return
      allocate(cell_info(2,d0), cell_faces(2,nentries), ends(2,nfaces), xy(2,nvertices))
      rc = h5_read_i32(fid, trim(p2d)//'/Cells Face and Orientation Info', cell_info, size(cell_info))
      if (rc /= size(cell_info)) return
      if (any(cell_info(:,:nreal) < 0) .or. any(cell_info(1,:nreal) > nentries-cell_info(2,:nreal))) return
      rc = h5_read_i32(fid, trim(p2d)//'/Cells Face and Orientation Values', cell_faces, size(cell_faces))
      if (rc /= size(cell_faces)) return
      if (any(cell_faces(1,:) < 0) .or. any(cell_faces(1,:) >= nfaces)) return
      rc = h5_dims(fid, trim(p2d)//'/Faces FacePoint Indexes', ndims, d0, d1)
      if (rc /= 0 .or. d0 /= nfaces .or. d1 /= 2) return
      rc = h5_read_i32(fid, trim(p2d)//'/Faces FacePoint Indexes', ends, size(ends))
      if (rc /= size(ends)) return
      if (any(ends < 0) .or. any(ends >= nvertices)) return
      ends = ends + 1
      rc = h5_read_f64(fid, trim(p2d)//'/FacePoints Coordinate', xy, size(xy))
      if (rc /= size(xy)) return
      mesh_loaded = .true.
      if (equation /= 0 .and. equation /= 1) return
      allocate(tangent_faces(3,2,nfaces), tangent_weights(3,2,nfaces))
      do edge = 1, nfaces
        adjacent_cells = 0
        do endpoint = 1, 2
          cell = f_cells(endpoint,edge)+1
          tangent_faces(:,endpoint,edge) = edge
          tangent_weights(:,endpoint,edge) = 0.0d0
          if (cell < 1 .or. cell > nreal) cycle
          call tangent_stencil(edge, cell, cell_info, cell_faces, ends, f_nlen, &
                               tangent_faces(:,endpoint,edge), tangent_weights(:,endpoint,edge))
          if (any(tangent_weights(:,endpoint,edge) /= 0.0d0)) adjacent_cells = adjacent_cells+1
        end do
        if (adjacent_cells == 2) tangent_weights(:,:,edge) = 0.5d0*tangent_weights(:,:,edge)
      end do
      if (equation /= 1) return
      allocate(face_vel(2,nfaces), vertex_vel(2,nvertices), vertex_weight(nvertices))
      vertex_weight = 0.0d0
      do edge = 1, nfaces
        do endpoint = 1, 2
          point = ends(endpoint,edge)
          vertex_weight(point) = vertex_weight(point) + 1.0d0/max(1.0d-9,f_nlen(3,edge))
        end do
      end do
      where (vertex_weight > 0.0d0) vertex_weight = 1.0d0 / vertex_weight
    end subroutine load_mesh

    real(real64) function mesh_parameter(name, fallback) result(value)
      character(len=*), intent(in) :: name
      real(real64), intent(in) :: fallback
      real(real64) :: attr_value
      integer :: status
      status = h5_attr_f64(fid, plan_group, name, attr_value, mesh_idx)
      value = fallback
      if (status == 0) value = attr_value
    end function mesh_parameter
  end subroutine run_fv2d

end module fv2d_subgrid_solver
