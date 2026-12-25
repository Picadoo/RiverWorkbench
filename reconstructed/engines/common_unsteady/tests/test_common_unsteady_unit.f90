! test_common_unsteady_unit.f90
! Standalone Fortran unit test suite for common_unsteady physics & math kernels:
!   1. 2D subgrid cell volume-elevation & inverse (cell_vol_area_2d, cell_z_from_vol_2d)
!   2. 2D subgrid face hydraulic properties (face_props_2d)
!   3. 2D upwind & C1 steep-cascade face WSE (internal_face_zf)
!   4. 1D HTAB interpolation & normal-depth BC bisection (interp_htab, find_normal_wse)
!   5. 1D broad-crested weir submergence, gate flow & FHWA culvert control
!   6. Pipe network conduit geometry (circular, Preissmann slot, box) & surface inlet capture

program test_common_unsteady_unit
  use, intrinsic :: iso_c_binding, only : c_int32_t, c_double
  use, intrinsic :: iso_fortran_env, only : real64, int32
  use bfile_parser, only : MAX_BC, nav_dam_t, hydro_bc_t, modpuls_rc_t, rule_set_t, rule_op_t, &
                           rule_gate_t, pump_sta_1d_t, str_ieq, format_ras_timestamp, &
                           sim_params_t, parse_u_file, BC_FLOW_US, output_grid, integration_step, eval_ts
  use fv2d_subgrid_solver, only : cell_vol_area_2d, cell_z_from_vol_2d, fill_initial_stage, &
                                  add_stage_gradients, subgrid_face_level, win32_par_eval_2d_faces, &
                                  face_tangent, diffusion_flux, apply_plan_series, &
                                  face_props_2d, internal_face_zf, compute_2d_grad_z, dwe_face_level, &
                                  swe_elm_eddy_visc, swe_elm_advect_face, trace_elm_face, tangent_stencil, &
                                  reconstruct_2d_cell_vel, compute_2d_vel_grad, &
                                  pcg_active_csr, win32_par_get_threads, &
                                  win32_par_set_threads, win32_par_csr_spmv_dot, &
                                  win32_par_test_axpb
  use unet1d_solver, only : xs_geom_t, struct_conn_t, gate_grp_t, culv_grp_t, &
                            interp_htab, interp_htab_parts, find_normal_wse, critical_stage, &
                            inertia_factor, momentum_flux, sa_geom_t, sa_vol_area, &
                            weir_submergence, ogee_weir_factor, weir_flow_sub, &
                            gate_flow_sub, culvert_flow_sub, lateral_struct_cell_q, &
                            read_gate_head_reference, &
                            interp_pt_curve, proptab_flow_sub, inline_struct_q, compute_xs_props_from_se, &
                            eval_modpuls_z, solve_navdam_opening, overflow_motion_t, overflow_limit, &
                            advance_overflow, &
                            eval_pump_1d_q, eval_rules_and_pumps_1d
  use pipes_lava_driver, only : pipe_table_t, pipe_storage, pipe_conductance, &
                                pipe_geom_props, pipe_segment_flux, condense_pipe_tridiag, &
                                pump_ramp_step, step_pump_outlet_cell, &
                                eval_pipe_inlet_capture, &
                                clear_pipe_2d_coupling, p2d_active, p2d_n_nodes, &
                                p2d_n_conn, p2d_conn_node, p2d_conn_area, p2d_conn_cell, &
                                p2d_has_top, p2d_top_surch, p2d_has_side, p2d_side_surch, &
                                p2d_top_el, p2d_top_oa, p2d_top_ocd, p2d_top_wl, p2d_top_wcd, &
                                p2d_side_el, p2d_side_rise, p2d_side_span, p2d_side_ocd, p2d_side_wcd
  implicit none

  integer(c_int32_t) :: n_pass, n_fail

  n_pass = 0_c_int32_t
  n_fail = 0_c_int32_t

  call test_output_timestamps(n_pass, n_fail)
  call test_2d_cell_ve(n_pass, n_fail)
  call test_initial_stage(n_pass, n_fail)
  call test_plan_series(n_pass, n_fail)
  call test_2d_face_props(n_pass, n_fail)
  call test_2d_internal_face_zf(n_pass, n_fail)
  call test_diffusion_faces(n_pass, n_fail)
  call test_structure_heads(n_pass, n_fail)
  call test_rating_intersections(n_pass, n_fail)
  call test_1d_normal_depth(n_pass, n_fail)
  call test_momentum(n_pass, n_fail)
  call test_storage_and_inflows(n_pass, n_fail)
  call test_1d_weir_gate_culvert(n_pass, n_fail)
  call test_pipe_and_inlet_hydraulics(n_pass, n_fail)
  call test_2d_swe_elm_kernels(n_pass, n_fail)
  call test_1d_ogee_and_lateral_multicell(n_pass, n_fail)
  call test_pipe_segment_and_condensation(n_pass, n_fail)
  call test_pipe_tables(n_pass, n_fail)
  call test_wave3_physics_fixes(n_pass, n_fail)
  call test_overflow_motion(n_pass, n_fail)
  call test_u1_navdam_pool_control(n_pass, n_fail)
  call test_u2_rule_gates_and_pumps(n_pass, n_fail)
  call test_u3_neg_datum_and_multigate(n_pass, n_fail)
  call test_u4_modpuls_routing(n_pass, n_fail)
  call test_win32_par_pool_determinism(n_pass, n_fail)

  write(*, '(A)') '============================================================'
  write(*, '(A,I0,A,I0,A)') 'common_unsteady Fortran Unit Tests: ', n_pass, ' passed, ', n_fail, ' failed'
  write(*, '(A)') '============================================================'
  if (n_fail /= 0_c_int32_t) then
    error stop 1
  end if

contains

  subroutine test_structure_heads(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    type(struct_conn_t) :: inline, bridge
    type(culv_grp_t) :: culverts(1)
    type(gate_grp_t) :: gates(2)
    type(xs_geom_t) :: xs
    type(hydro_bc_t), save :: bounds(MAX_BC)
    real(real64) :: q, ht(23,2), empty(1), expected
    real(real64), parameter :: g=9.81d0, tol=1.d-8
    bridge%pt_nc=2
    bridge%pt_idx=[0,3]
    bridge%pt_cnt=[3,2]
    bridge%pt_hw=[0.d0,2.d0,3.d0,1.d0,2.d0]
    bridge%pt_q=[0.d0,2.d0,6.d0,0.d0,2.d0]
    bridge%has_pt=.true.
    call assert_close('Low tailwater and small head difference',proptab_flow_sub(.750001d0,.75d0,bridge), &
        2.d-6, tol,n_pass,n_fail)
    call assert_close('Reversed low tailwater limit',proptab_flow_sub(.75d0,.750001d0,bridge), &
        -2.d-6, tol,n_pass,n_fail)
    call assert_close('Free capacity at a dry outlet',proptab_flow_sub(1.5d0,0.d0,bridge),1.5d0,tol,n_pass,n_fail)
    gates%str_idx=1
    gates(1)%name='First'
    gates(2)%name='Second'
    gates%width=5.d0
    gates%invert=20.d0
    gates%height=10.d0
    gates%method=0
    gates%openings=1
    gates%sluice_cd=.6d0
    gates%radial_cd=.6d0
    gates%orif_cd=.8d0
    call read_gate_head_reference(1,'Second','1',gates)
    call read_gate_head_reference(1,'First','0',gates)
    call read_gate_head_reference(1,'First','1',gates)
    call assert_close('Head above sill',gate_flow_sub(30.d0,20.d0,gates(1),4.d0,g),12.d0*sqrt(196.2d0),tol,n_pass,n_fail)
    call assert_close('Head above centre',gate_flow_sub(30.d0,20.d0,gates(2),4.d0,g),12.d0*sqrt(156.96d0),tol,n_pass,n_fail)
    expected=10.d0*sqrt(2.d0*g*2.65d0)*(.6d0*sqrt(3.d0)+.8d0)
    call assert_close('Submergence transition',gate_flow_sub(30.d0,27.35d0,gates(1),4.d0,g),expected,tol,n_pass,n_fail)
    call assert_close('Reverse submergence transition',gate_flow_sub(27.35d0,30.d0,gates(1),4.d0,g),-expected,tol,n_pass,n_fail)
    inline%kind=1
    inline%weir_elev=100.d0
    inline%weir_len=0.d0
    gates(1)%use_ctrl_open=.true.
    gates(1)%ctrl_open=4.d0
    ht=0.d0
    empty=0.d0
    ht(1,:)=[15.d0,40.d0]
    ht(3,:)=20.d0
    ht(21,:)=1.125d0
    xs%n_pts=2
    xs%i_start=1
    xs%z_min=15.d0
    q=inline_struct_q(inline,30.d0,20.d0,xs,xs,ht,empty,empty,gates,1,culverts,0,1,bounds,0.d0,g,1.d0,40.d0)
    expected=12.d0*sqrt(196.2d0+4.5d0)
    call assert_close('Approach velocity head',q,expected,tol,n_pass,n_fail)
    q=inline_struct_q(inline,20.d0,30.d0,xs,xs,ht,empty,empty,gates,1,culverts,0,1,bounds,0.d0,g,1.d0,-40.d0)
    call assert_close('Reverse approach velocity head',q,-expected,tol,n_pass,n_fail)
  end subroutine test_structure_heads

  subroutine test_rating_intersections(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    type(struct_conn_t) :: bridge
    real(real64), parameter :: tol = 1.d-12
    bridge%has_pt = .true.
    bridge%pt_nc = 3
    bridge%pt_idx = [0,4,6]
    bridge%pt_cnt = [4,2,2]
    ! Both tailwater curves meet the first (free-flow) curve. Beyond
    ! the intersection their final tangents would give opposite errors.
    bridge%pt_hw = [0.d0,2.d0,3.d0,4.d0,1.d0,2.d0,2.d0,3.d0]
    bridge%pt_q = [0.d0,2.d0,6.d0,10.d0,0.d0,2.d0,0.d0,6.d0]
    call assert_close('Shallow tailwater joins free flow', interp_pt_curve(bridge,2,2.5d0), 4.d0, tol, n_pass,n_fail)
    call assert_close('Deep tailwater joins free flow', interp_pt_curve(bridge,3,3.5d0), 8.d0, tol, n_pass,n_fail)
    call assert_close('Free flow extension', interp_pt_curve(bridge,1,5.d0), 14.d0, tol, n_pass,n_fail)
    call assert_close('Intersection retained', interp_pt_curve(bridge,2,2.d0), 2.d0, tol, n_pass,n_fail)
    call assert_close('Below intersection', interp_pt_curve(bridge,2,1.25d0), .5d0, tol, n_pass,n_fail)
    call assert_close('Forward across both joins', proptab_flow_sub(4.d0,1.25d0,bridge), 10.d0, tol, n_pass,n_fail)
    call assert_close('Reverse across both joins', proptab_flow_sub(1.25d0,4.d0,bridge), -10.d0, tol, n_pass,n_fail)
    call assert_close('No head difference', proptab_flow_sub(2.d0,2.d0,bridge), 0.d0, tol, n_pass,n_fail)
    bridge%pt_q(6) = 1.d0
    call assert_close('Separate branch keeps its slope', interp_pt_curve(bridge,2,2.5d0), 1.5d0, tol, n_pass,n_fail)
    bridge%pt_cnt(2) = 1
    call assert_close('Single-point curve', interp_pt_curve(bridge,2,2.5d0), 0.d0, tol, n_pass,n_fail)
  end subroutine test_rating_intersections

  subroutine test_output_timestamps(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    real(real64), parameter :: midnight = 2458849.5d0
    real(real64) :: duration, interval, t, dt, sample_time, sample_dt
    integer :: stride, steps, frames, step
    logical :: identical
    character(len=19) :: seconds
    character(len=22) :: millis
    call output_grid(180.0d0, 60.0d0, 0.2d0, duration, interval, stride, steps, frames)
    identical = steps == 900 .and. stride == 300 .and. frames == 4
    do step = 1, steps
      call integration_step(step, stride, 0.2d0, duration, interval, t, dt)
      call integration_step(step, 1, 0.2d0, duration, 0.2d0, sample_time, sample_dt)
      identical = identical .and. t == sample_time .and. dt == sample_dt
    end do
    call assert_true('Aligned output intervals give identical integration steps', identical, n_pass, n_fail)
    call output_grid(10.0d0, 0.1d0, 0.1d0, duration, interval, stride, steps, frames)
    call assert_true('No extra fractional step at last frame', steps == 100 .and. frames == 101, n_pass, n_fail)
    call output_grid(11.0d0, 6.0d0, 2.0d0, duration, interval, stride, steps, frames)
    call integration_step(steps, stride, 2.0d0, duration, interval, t, dt)
    call assert_true('Short final step retained', t == 11.0d0 .and. dt == 1.0d0, n_pass, n_fail)
    call output_grid(11.0d0, 5.0d0, 2.0d0, duration, interval, stride, steps, frames)
    call integration_step(3, stride, 2.0d0, duration, interval, t, dt)
    call assert_true('Unaligned outputs preserve interval endpoint', steps == 7 .and. t == 5.0d0 .and. dt == 1.0d0, &
                     n_pass, n_fail)
    call format_ras_timestamp(midnight + 0.2d0 / 86400.0d0, seconds, millis)
    call assert_true('Subsecond output', millis == '01Jan2020 00:00:00:200', n_pass, n_fail)
    call format_ras_timestamp(midnight - 0.001d0 / 86400.0d0, seconds, millis)
    call assert_true('Last millisecond of year', seconds == '31Dec2019 23:59:59' .and. &
                     millis == '31Dec2019 23:59:59:999', n_pass, n_fail)
    call format_ras_timestamp(midnight - 0.0001d0 / 86400.0d0, seconds, millis)
    call assert_true('Millisecond rollover', millis == '01Jan2020 00:00:00:000', n_pass, n_fail)
  end subroutine test_output_timestamps

  subroutine assert_close(label, got, expected, tol, n_pass, n_fail)
    character(len=*), intent(in) :: label
    real(real64), intent(in) :: got, expected, tol
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    real(real64) :: diff
    diff = abs(got - expected)
    if (diff <= tol .and. got == got) then
      n_pass = n_pass + 1_c_int32_t
      write(*, '(A,A,A,F14.6,A,F14.6,A,ES9.2,A)') &
        '  [PASS] ', label, ' (got=', got, ', exp=', expected, ', diff=', diff, ')'
    else
      n_fail = n_fail + 1_c_int32_t
      write(*, '(A,A,A,F14.6,A,F14.6,A,ES9.2,A,ES9.2,A)') &
        '  [FAIL] ', label, ' (got=', got, ', exp=', expected, ', diff=', diff, ' > tol=', tol, ')'
    end if
  end subroutine assert_close

  subroutine assert_true(label, cond, n_pass, n_fail)
    character(len=*), intent(in) :: label
    logical, intent(in) :: cond
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    if (cond) then
      n_pass = n_pass + 1_c_int32_t
      write(*, '(A,A)') '  [PASS] ', label
    else
      n_fail = n_fail + 1_c_int32_t
      write(*, '(A,A)') '  [FAIL] ', label
    end if
  end subroutine assert_true

  ! ==========================================================================
  ! Group 1: 2D Subgrid Cell Volume-Elevation & Inverse
  ! ==========================================================================
  subroutine test_2d_cell_ve(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    integer(c_int32_t) :: ve_info(2, 2)
    real(real64) :: ve_vals(2, 4)
    real(real64) :: vol, awet, z_rt, z_test, mixing_area
    integer :: k
    real(real64), parameter :: z_probes(5) = [99.5d0, 100.0d0, 100.5d0, 102.0d0, 105.0d0]

    write(*, '(A)') '[Group 1] 2D Subgrid Cell Volume-Elevation (cell_vol_area_2d / cell_z_from_vol_2d)'
    ! Cell 1: convex subgrid V-E table (z = 100, 101, 103, 104; V = 0, 50, 450, 850; surf_area = 400)
    ve_info(:, 1) = [0_c_int32_t, 4_c_int32_t]
    ve_vals(:, 1) = [100.0d0,   0.0d0]
    ve_vals(:, 2) = [101.0d0,  50.0d0]
    ve_vals(:, 3) = [103.0d0, 450.0d0]
    ve_vals(:, 4) = [104.0d0, 850.0d0]
    ! Cell 2: fallback prism (np = 0)
    ve_info(:, 2) = [0_c_int32_t, 0_c_int32_t]

    ! Dry cell right-hand derivative
    call cell_vol_area_2d(1, ve_info, ve_vals, 400.0d0, 100.0d0, 99.5d0, vol, awet)
    call assert_close('dry cell vol = 0', vol, 0.0d0, 1.0d-12, n_pass, n_fail)
    call assert_close('dry cell right-hand dV/dz = 50', awet, 50.0d0, 1.0d-9, n_pass, n_fail)

    ! Interior subgrid interval [101, 103]: V(102) = 250, dV/dz = 200
    call cell_vol_area_2d(1, ve_info, ve_vals, 400.0d0, 100.0d0, 102.0d0, vol, awet, mixing_area)
    call assert_close('mixing area interpolates slopes', mixing_area, 300.0d0, 1.0d-9, n_pass, n_fail)
    call assert_close('interior V(102) = 250', vol, 250.0d0, 1.0d-9, n_pass, n_fail)
    call assert_close('interior dV/dz(102) = 200', awet, 200.0d0, 1.0d-9, n_pass, n_fail)

    ! Above-top extrapolation: V(106) = 850 + 400*(106-104) = 1650
    call cell_vol_area_2d(1, ve_info, ve_vals, 400.0d0, 100.0d0, 106.0d0, vol, awet)
    call assert_close('above-top V(106) = 1650', vol, 1650.0d0, 1.0d-9, n_pass, n_fail)
    call assert_close('above-top awet = 400', awet, 400.0d0, 1.0d-9, n_pass, n_fail)

    ! Exact round-trip V -> z -> V for all wet regimes
    do k = 2, 5
      z_test = z_probes(k)
      call cell_vol_area_2d(1, ve_info, ve_vals, 400.0d0, 100.0d0, z_test, vol, awet)
      z_rt = cell_z_from_vol_2d(1, ve_info, ve_vals, 400.0d0, 100.0d0, vol)
      call assert_close('cell V-E round-trip z', z_rt, z_test, 1.0d-9, n_pass, n_fail)
    end do

    ! Fallback prism cell
    call cell_vol_area_2d(2, ve_info, ve_vals, 250.0d0, 50.0d0, 52.0d0, vol, awet)
    call assert_close('prism fallback V = 500', vol, 500.0d0, 1.0d-9, n_pass, n_fail)
    z_rt = cell_z_from_vol_2d(2, ve_info, ve_vals, 250.0d0, 50.0d0, vol)
    call assert_close('prism fallback inverse z = 52', z_rt, 52.0d0, 1.0d-9, n_pass, n_fail)
  end subroutine test_2d_cell_ve

  subroutine test_plan_series(n_pass, n_fail)
    use, intrinsic :: ieee_arithmetic, only: ieee_value, ieee_quiet_nan
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    type(hydro_bc_t) :: bc
    real(real64) :: data(2,3)
    logical :: ok

    data(1,:) = [-60.d0,0.d0,90.d0]/86400.d0
    data(2,:) = [-2.d0,4.d0,7.d0]
    call apply_plan_series(bc,data,ok)
    call assert_true('Read an HDF-only series', ok .and. bc%n_pts == 3, n_pass, n_fail)
    call assert_close('Relative time before start', eval_ts(bc,-30.d0), 1.d0, 1.d-10, n_pass, n_fail)
    call assert_close('Irregular time interpolation', eval_ts(bc,60.d0), 6.d0, 1.d-10, n_pass, n_fail)
    data(1,2) = -61.d0/86400.d0
    call apply_plan_series(bc,data,ok)
    call assert_true('Reject out-of-order time', .not. ok, n_pass, n_fail)
    data(1,2) = 0.d0
    data(2,2) = ieee_value(0.d0,ieee_quiet_nan)
    call apply_plan_series(bc,data,ok)
    call assert_true('Reject nonfinite discharge', .not. ok, n_pass, n_fail)
    call assert_close('Rejected series preserves input', eval_ts(bc,0.d0), 4.d0, 1.d-10, n_pass, n_fail)
    data(2,2) = 6.d0
    call apply_plan_series(bc,data(:,2:),ok)
    call assert_true('Shorter replacement series', ok .and. size(bc%vals) == 2, n_pass, n_fail)
    call assert_close('New hydrograph replaces old discharge', eval_ts(bc,0.d0), 6.d0, 1.d-10, n_pass, n_fail)
    call apply_plan_series(bc,data(:,3:),ok)
    call assert_close('Single point hydrograph', eval_ts(bc,150.d0), 7.d0, 1.d-10, n_pass, n_fail)
  end subroutine test_plan_series

  subroutine test_initial_stage(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    ! Cells 1--2--3--4 form a chain. Cell 5 is isolated. The diagonal
    ! precedes the neighbors in each CSR row. Face cell indices start at 0.
    integer(int32), parameter :: ia(6) = [1, 3, 6, 9, 11, 12]
    integer(int32), parameter :: ja(11) = [1,2, 2,1,3, 3,2,4, 4,3, 5]
    integer(int32), parameter :: faces(2,4) = reshape([5,0, 3,6, 4,7, 8,4], [2,4])
    real(real64), parameter :: sill(11) = [0.d0,1.d0, 0.d0,1.d0,2.d0, 0.d0,2.d0,3.d0, 0.d0,3.d0, 0.d0]
    real(real64), parameter :: face_min(4) = [1.d0,1.d0,3.d0,1.d0], fraction(4) = [0.5d0,1.d0,1.d0,0.d0]
    real(real64) :: bed(5), level(9), gradient(2,5), inverse(3,5), normals(3,4)
    logical :: visited(5)
    integer :: queue(5)

    bed = 0.d0
    level = 0.d0
    level(2) = 3.d0
    call fill_initial_stage(3.d0, [1,1,3,4], faces, face_min, fraction, bed, level(:5), ia, ja, sill, visited, queue)
    call assert_true('Initial stage passes equal levels and reversed faces', all(level(:3) == 3.d0), n_pass, n_fail)
    call assert_true('Dry sill, uncovered face and ghost cells stay dry', all(level(4:) == 0.d0), n_pass, n_fail)
    call fill_initial_stage(2.d0, [2], faces, face_min, fraction, bed, level(:5), ia, ja, sill, visited, queue)
    call assert_true('Separate pools keep distinct initial stages', all(level(:4) == [3.d0,3.d0,3.d0,2.d0]), n_pass, n_fail)
    call fill_initial_stage(4.d0, [2], faces, face_min, fraction, bed, level(:5), ia, ja, sill, visited, queue)
    call assert_true('Overtopping connects both pools only', all(level(:4) == 4.d0) .and. level(5) == 0.d0, n_pass, n_fail)
    level(:4) = [0.d0,5.d0,0.d0,0.d0]
    call fill_initial_stage(4.d0, [1], faces, face_min, fraction, bed, level(:5), ia, ja, sill, visited, queue)
    call assert_true('Higher initial water stops propagation', all(level(:4) == [4.d0,5.d0,0.d0,0.d0]), n_pass, n_fail)
    bed(2) = 4.d0
    level(:5) = bed
    call fill_initial_stage(4.d0, [1], faces, face_min, fraction, bed, level(:5), ia, ja, sill, visited, queue)
    call assert_true('Cell at dry elevation blocks filling', level(3) == 0.d0, n_pass, n_fail)
    level = [4.d0,0.d0,0.d0,2.d0,0.d0, 2.d0,3.d0,3.d0,0.d0]
    inverse = 0.d0
    inverse(1,:) = 1.d0
    inverse(3,:) = 1.d0
    normals = 0.d0
    normals(1,:) = [-1.d0,1.d0,1.d0,-1.d0]
    gradient = 0.d0
    call add_stage_gradients([1,2,3], faces, normals, [2.d0,2.d0,2.d0,2.d0], face_min, level, inverse, gradient)
    call assert_close('Outflow slope with reversed normal', gradient(1,1), -1.d0, 1.d-12, n_pass, n_fail)
    call assert_close('Inflow slope at wet stage', gradient(1,4), 0.5d0, 1.d-12, n_pass, n_fail)
    call assert_close('No boundary slope at dry sill', gradient(1,5), 0.d0, 1.d-12, n_pass, n_fail)
  end subroutine test_initial_stage

  ! ==========================================================================
  ! Group 2: 2D Subgrid Face Hydraulic Properties (face_props_2d)
  ! ==========================================================================
  subroutine test_2d_face_props(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    integer(c_int32_t) :: fa_info(2, 1)
    real(real64) :: fa_vals(4, 3)
    real(real64) :: area_f, wp_f, mann_f, r_small, r_full

    write(*, '(A)') '[Group 2] 2D Subgrid Face Properties (face_props_2d)'
    ! Face 1: length = 20, z = [10, 12, 15], A = [0, 30, 90], WP = [0, 22, 26], n = [0.03, 0.03, 0.04]
    fa_info(:, 1) = [0_c_int32_t, 3_c_int32_t]
    fa_vals(:, 1) = [10.0d0,  0.0d0,  0.0d0, 0.030d0]
    fa_vals(:, 2) = [12.0d0, 30.0d0, 22.0d0, 0.030d0]
    fa_vals(:, 3) = [15.0d0, 90.0d0, 26.0d0, 0.040d0]

    ! Below minimum
    call face_props_2d(1, fa_info, fa_vals, 20.0d0, 0.035d0, 9.5d0, area_f, wp_f, mann_f)
    call assert_close('dry face area = 0', area_f, 0.0d0, 1.0d-12, n_pass, n_fail)
    call assert_close('dry face mann = 0.03', mann_f, 0.030d0, 1.0d-9, n_pass, n_fail)

    ! First interval smooth R -> 0: at w = 0.1 (zf = 10.2), A = 3.0, WP = 22.0 -> R = 0.1 * (30/22)
    call face_props_2d(1, fa_info, fa_vals, 20.0d0, 0.035d0, 10.2d0, area_f, wp_f, mann_f)
    r_small = area_f / wp_f
    r_full = 30.0d0 / 22.0d0
    call assert_close('first-interval A = 3.0', area_f, 3.0d0, 1.0d-9, n_pass, n_fail)
    call assert_close('first-interval smooth R = 0.1*R1', r_small, 0.1d0 * r_full, 1.0d-9, n_pass, n_fail)

    ! Interior midpoint zf = 13.5 (w = 0.5 between 12 and 15)
    call face_props_2d(1, fa_info, fa_vals, 20.0d0, 0.035d0, 13.5d0, area_f, wp_f, mann_f, r_full)
    call assert_close('SWE tabulated radius', r_full, 0.5d0*(30.0d0/22.0d0+90.0d0/26.0d0), 1.0d-9, n_pass, n_fail)
    call assert_close('interior face A = 60', area_f, 60.0d0, 1.0d-9, n_pass, n_fail)
    call assert_close('interior face WP = 24', wp_f, 24.0d0, 1.0d-9, n_pass, n_fail)
    call assert_close('interior face mann = 0.035', mann_f, 0.035d0, 1.0d-9, n_pass, n_fail)

    ! Above-top open-water extrapolation: zf = 17 -> A = 90 + 20*2 = 130, WP stays 26
    call face_props_2d(1, fa_info, fa_vals, 20.0d0, 0.035d0, 17.0d0, area_f, wp_f, mann_f)
    call assert_close('above-top face A = 130', area_f, 130.0d0, 1.0d-9, n_pass, n_fail)
    call assert_close('above-top open-water constant WP = 26', wp_f, 26.0d0, 1.0d-9, n_pass, n_fail)
  end subroutine test_2d_face_props

  ! ==========================================================================
  ! Group 3: 2D Upwind & Cascade Face WSE (internal_face_zf)
  ! ==========================================================================
  subroutine test_diffusion_faces(n_pass, n_fail)
    integer(int32), intent(inout) :: n_pass, n_fail
    integer(int32) :: info(2,1), faces(2,5), ends(2,5), neighbors(3,2)
    integer(int32) :: cells(2,4), internal(4), table_info(2,4), active(4)
    real(real64) :: normals(3,5), weights(3,2), slope(5), tangent, cf, q
    real(real64) :: z(2), bed(2), crest(4), spacing(4), table(4,4), velocity(4), area(4), coeff(4), flow(4)
    integer :: i

    ! An irregular pentagon with unsorted face ids. Only edges 2 and 5
    ! touch edge 1. The other two slopes must have no effect.
    info(:,1) = [0,5]
    faces(1,:) = [2,1,3,4,0]
    faces(2,:) = 1
    ends = reshape([1,2, 2,3, 3,4, 4,5, 5,1],shape(ends))
    normals(1,:) = [1.d0, 0.6d0, -0.8d0, -1.d0, 0.d0]
    normals(2,:) = [0.d0, 0.8d0,  0.6d0,  0.d0,-1.d0]
    normals(3,:) = 1.d0
    slope = [0.03d0, 0.05d0, 9.d0, 7.d0, -0.04d0]
    call tangent_stencil(1, 1, info, faces, ends, normals, neighbors(:,1), weights(:,1))
    neighbors(:,2) = 1
    weights(:,2) = 0.d0
    tangent = face_tangent(slope, neighbors, weights)
    call assert_close('DWE pentagon tangent', tangent, 0.04d0, 1.d-14, n_pass, n_fail)
    normals(1:2,5) = -normals(1:2,5)
    slope(5) = -slope(5)
    call tangent_stencil(1, 1, info, faces, ends, normals, neighbors(:,1), weights(:,1))
    call assert_close('DWE reversed boundary normal', face_tangent(slope, neighbors, weights), &
                      tangent, 1.d-14, n_pass, n_fail)
    weights(:,1) = 0.5d0*weights(:,1)
    weights(1,2) = 0.5d0
    neighbors(1,2) = 3
    slope(3) = 0.d0
    call assert_close('DWE dry neighbor and two-sided average', face_tangent(slope, neighbors, weights), &
                      0.02d0, 1.d-14, n_pass, n_fail)
    call diffusion_flux(sqrt(0.05d0), 0.03d0, tangent, 0.6d0, 0.75d0, cf, q)
    call assert_close('DWE implicit conductance', cf, 0.75d0, 1.d-14, n_pass, n_fail)
    call assert_close('DWE theta weighted old head', q, 0.15d0, 1.d-14, n_pass, n_fail)
    call diffusion_flux(1.d-4, 1.d-8, 0.d0, 1.d-6, 1.d0, cf, q)
    call assert_close('DWE resolves small nonzero slopes in flat pools', cf, 1.d0, 1.d-14, n_pass, n_fail)
    call diffusion_flux(sqrt(1.d-10), 0.d0, 0.d0, 0.d0, 1.d0, cf, q)
    call assert_close('DWE still water finite conductance', cf, 1.d0, 1.d-14, n_pass, n_fail)
    call assert_close('DWE still water flux', q, 0.d0, 1.d-14, n_pass, n_fail)

    ! Three internal faces with identical heads, but different radii and
    ! sill elevations. A fourth face is external and must stay inactive.
    do i = 1, 4
      cells(:,i) = [0,1]
      table_info(:,i) = [0,2]
    end do
    internal = [1,1,1,0]
    z = [1.d0,0.d0]
    bed = 0.d0
    crest = [0.d0,0.d0,1.d0,0.d0]
    spacing = 2.d0
    velocity = 0.d0
    table(:,1) = [0.d0,0.d0,0.d0,0.05d0]
    table(:,2) = [1.d0,1.d0,1.d0,0.05d0]
    table(:,3) = table(:,1)
    table(:,4) = [1.d0,5.d-7,1.d0,0.05d0]
    table_info(1,2) = 2
    call win32_par_eval_2d_faces(4, 0, 0, 0, 1.d0, 9.81d0, 1.d0, 1.d0, 0.05d0, 0.d0, 0.d0, &
         cells, internal, z, bed, bed, crest, spacing, normals, table_info, table, &
         velocity, velocity, velocity, coeff, flow, area, active)
    call assert_close('DWE wet conveyance over distance', coeff(1), 10.d0, 1.d-12, n_pass, n_fail)
    call assert_close('DWE vanishing radius rejected', area(2), 0.d0, 1.d-14, n_pass, n_fail)
    call assert_close('DWE only resolved internal face active', real(sum(abs(active-[1,0,0,0])),real64), &
                      0.d0, 0.d0, n_pass, n_fail)
  end subroutine test_diffusion_faces

  subroutine test_2d_internal_face_zf(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    real(real64) :: zf1, zf2, zf_prev, zf_cur, z_dn
    integer :: k

    write(*, '(A)') '[Group 3] 2D Upwind & Cascade Face WSE (internal_face_zf)'
    ! Dry face
    ! A 4 m water column above a 10 m bed drop contributes 4^2/(2*10).
    zf1 = dwe_face_level(104.d0, 98.d0, 100.d0, 90.d0, 100.d0)
    call assert_close('DWE free drop', zf1, 100.8d0, 1.d-12, n_pass, n_fail)
    zf2 = dwe_face_level(98.d0, 104.d0, 90.d0, 100.d0, 100.d0)
    call assert_close('DWE reverse drop', zf2, zf1, 1.d-12, n_pass, n_fail)
    zf1 = dwe_face_level(104.d0, 102.d0, 100.d0, 90.d0, 100.d0)
    call assert_close('DWE partially submerged', zf1, 102.6d0, 1.d-12, n_pass, n_fail)
    zf2 = subgrid_face_level(1, 104.d0, 102.d0, 100.d0, 90.d0, 100.d0)
    call assert_close('SWE-ELM partially submerged', zf2, 102.6d0, 1.d-12, n_pass, n_fail)
    zf1 = dwe_face_level(98.d0, 99.d0, 96.d0, 94.d0, 100.d0)
    call assert_close('DWE dry sill', zf1, 100.d0, 1.d-12, n_pass, n_fail)
    zf1 = dwe_face_level(104.d0, 101.d0, 100.d0, 100.d0, 100.d0)
    call assert_close('DWE flat bed', zf1, 104.d0, 1.d-12, n_pass, n_fail)

    zf1 = internal_face_zf(98.0d0, 99.0d0, 97.0d0, 98.0d0, 100.0d0)
    call assert_close('dry face zf = fmin', zf1, 100.0d0, 1.0d-12, n_pass, n_fail)

    ! Deeply submerged face (subm >= 0.5) -> exact upwind max(zL, zR)
    zf1 = internal_face_zf(104.0d0, 102.5d0, 95.0d0, 95.0d0, 100.0d0)
    zf2 = internal_face_zf(102.5d0, 104.0d0, 95.0d0, 95.0d0, 100.0d0)
    call assert_close('deeply submerged face upwind zf = zmax', zf1, 104.0d0, 1.0d-12, n_pass, n_fail)
    call assert_close('submerged face symmetry', zf1, zf2, 1.0d-12, n_pass, n_fail)

    ! Flat-bed shallow submerged face (cmin_dn = fmin -> p_drop = 0) stays exact upwind zmax
    zf1 = internal_face_zf(104.0d0, 101.0d0, 100.0d0, 100.0d0, 100.0d0)
    call assert_close('flat-bed shallow submerged face upwind zf = zmax', zf1, 104.0d0, 1.0d-12, n_pass, n_fail)

    ! Sloping-brink shallow submerged face (cmin_dn < fmin -> p_drop = 5/9, subm = 0.25)
    zf2 = internal_face_zf(104.0d0, 101.0d0, 100.0d0, 95.0d0, 100.0d0)
    call assert_close('sloping-brink shallow submerged p_drop blend', zf2, &
         100.0d0 + 4.0d0 * (1.0d0 - (1.0d0/3.0d0) * (5.0d0/9.0d0) * 0.5d0), 1.0d-12, n_pass, n_fail)

    ! C0 continuity across zmin = fmin- vs zmin = fmin+ for arbitrary drop
    zf1 = internal_face_zf(104.0d0, 99.9999d0, 95.0d0, 90.0d0, 100.0d0)
    zf2 = internal_face_zf(104.0d0, 100.0001d0, 95.0d0, 90.0d0, 100.0d0)
    call assert_close('cascade-to-submerged C0 continuity at zmin = fmin', zf1, zf2, 1.0d-3, n_pass, n_fail)

    ! Cascade continuity at zmax -> fmin+ matches fmin
    zf1 = internal_face_zf(100.0001d0, 90.0d0, 95.0d0, 90.0d0, 100.0d0)
    call assert_close('cascade continuity at zmax -> fmin+', zf1, 100.0d0, 1.0d-4, n_pass, n_fail)

    ! Cascade strict monotonicity and bounds as downstream WSE rises from 90 -> 100
    zf_prev = internal_face_zf(104.0d0, 90.0d0, 95.0d0, 90.0d0, 100.0d0)
    call assert_true('steep cascade bounded in (fmin, zmax)', zf_prev > 100.0d0 .and. zf_prev < 104.0d0, n_pass, n_fail)
    do k = 1, 10
      z_dn = 90.0d0 + dble(k)
      zf_cur = internal_face_zf(104.0d0, z_dn, 95.0d0, 90.0d0, 100.0d0)
      call assert_true('cascade monotonic increasing with z_dn', zf_cur >= zf_prev - 1.0d-12, n_pass, n_fail)
      zf_prev = zf_cur
    end do

    ! Dry-bed cascade vs deep wet-channel bank overflow drawdown (p_dn > 0)
    zf1 = internal_face_zf(104.0d0, 97.0d0, 100.0d0, 97.0d0, 100.0d0)  ! dry downstream bed (p_dn=0, p_drop=3/7)
    zf2 = internal_face_zf(104.0d0, 97.0d0, 100.0d0, 90.0d0, 100.0d0)  ! deep wet channel (p_dn=0.7, p_drop=10/14)
    call assert_close('dry-bed sloping brink exact p_drop formula', &
         zf1, 100.0d0 + 4.0d0 * (4.0d0/7.0d0) * (0.5d0 + ((1.0d0 - (1.0d0/3.0d0)*(3.0d0/7.0d0)) - 0.5d0)*(4.0d0/7.0d0)), &
         1.0d-12, n_pass, n_fail)
    call assert_true('wet-channel bank overflow draws down below dry-bed cascade', zf2 < zf1 .and. zf2 > 100.0d0, n_pass, n_fail)

    ! Sill-submergence physics: pooled ridge (fmin >> cmin_up) keeps near-flat head; sloping brink draws down
    zf1 = internal_face_zf(100.5d0, 90.0d0, 80.0d0, 85.0d0, 100.0d0)
    zf2 = internal_face_zf(100.5d0, 90.0d0, 100.0d0, 85.0d0, 100.0d0)
    call assert_true('pooled ridge sill keeps high head (alpha > 0.85)', &
         zf1 > 100.0d0 + 0.85d0 * 0.5d0, n_pass, n_fail)
    call assert_true('sloping brink draws down strongly (alpha < 0.35)', &
         zf2 < 100.0d0 + 0.35d0 * 0.5d0, n_pass, n_fail)
    call assert_true('deeper upstream pool raises cascade face WSE', zf1 > zf2, n_pass, n_fail)
  end subroutine test_2d_internal_face_zf

  ! ==========================================================================
  ! Group 4: 1D HTAB Interpolation & Normal-Depth BC Bisection
  ! ==========================================================================
  subroutine test_1d_normal_depth(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    type(xs_geom_t) :: xs
    real(real64) :: xval(23, 21)
    real(real64) :: b_w, n_man, phi_u, y, a_c, wp_c, k_c
    real(real64) :: area, conv, topw, a_ch, beta, alpha, z_norm, q_target, s0, q_check
    integer :: k

    write(*, '(A)') '[Group 4] 1D HTAB Interpolation & Normal-Depth Bisection (interp_htab / find_normal_wse)'
    ! Build analytical rectangular channel HTAB: B = 50 ft, z_bed = 100 ft, n = 0.030, US customary
    b_w = 50.0d0
    n_man = 0.030d0
    phi_u = 1.4859d0
    xval = 0.0d0
    do k = 1, 21
      y = dble(k - 1) * 1.0d0
      a_c = b_w * y
      wp_c = b_w + 2.0d0 * y
      if (y > 0.0d0) then
        k_c = (phi_u / n_man) * a_c * ((a_c / wp_c) ** (2.0d0 / 3.0d0))
      else
        k_c = 0.0d0
      end if
      xval(1, k)  = 100.0d0 + y
      xval(3, k)  = a_c
      xval(9, k)  = k_c
      xval(17, k) = b_w
      xval(21, k) = 1.0d0
    end do
    xs%i_start = 1
    xs%n_pts = 21
    xs%z_min = 100.0d0
    xs%z_max = 120.0d0

    ! Verify interp_htab at exact grid point y = 5.0 ft
    call interp_htab(xs, xval, 105.0d0, area, conv, topw, a_ch, beta)
    call assert_close('interp_htab area(y=5) = 250', area, 250.0d0, 1.0d-9, n_pass, n_fail)
    call assert_close('interp_htab topw = 50', topw, 50.0d0, 1.0d-9, n_pass, n_fail)

    ! A rectangular channel has critical depth (alpha * q^2 / g)^(1/3),
    ! with unit discharge q = Q / B. Use a depth between HTAB rows.
    q_target = b_w * sqrt(32.174d0 * 2.75d0**3)
    call assert_close('rectangular critical stage', critical_stage(xs, xval, q_target, 32.174d0), &
                      102.75d0, 1.0d-6, n_pass, n_fail)
    xval(21,:) = 1.331d0
    xval(23,:) = 1.12d0
    call interp_htab(xs, xval, 102.75d0, area, conv, topw, a_ch, beta, alpha)
    call assert_close('energy weighting coefficient', alpha, 1.331d0, 1.d-12, n_pass, n_fail)
    call assert_close('momentum weighting coefficient', beta, 1.12d0, 1.d-12, n_pass, n_fail)
    call assert_close('critical stage with velocity head correction', critical_stage(xs, xval, -q_target, 32.174d0), &
                      103.025d0, 1.0d-6, n_pass, n_fail)
    xval(21,:) = 1.0d0
    xval(23,:) = 1.0d0

    ! Normal depth bisection: Q = 2500 cfs, S0 = 0.001 -> verify K(z_norm)*sqrt(S0) == Q
    q_target = 2500.0d0
    s0 = 0.001d0
    z_norm = find_normal_wse(xs, xval, q_target, s0)
    call interp_htab(xs, xval, z_norm, area, conv, topw, a_ch, beta)
    q_check = conv * sqrt(s0)
    call assert_close('find_normal_wse mild slope Q balance', q_check, q_target, 1.0d-2, n_pass, n_fail)

    ! Steep slope / high flow test: Q = 15000 cfs, S0 = 0.005
    q_target = 15000.0d0
    s0 = 0.005d0
    z_norm = find_normal_wse(xs, xval, q_target, s0)
    call interp_htab(xs, xval, z_norm, area, conv, topw, a_ch, beta)
    q_check = conv * sqrt(s0)
    call assert_close('find_normal_wse steep slope Q balance', q_check, q_target, 1.0d-1, n_pass, n_fail)
  end subroutine test_1d_normal_depth

  subroutine test_momentum(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    call assert_close('LPI disabled', inertia_factor(.false., 2.0d0, 0.0d0, 4), 1.0d0, 0.0d0, n_pass, n_fail)
    call assert_close('diffusion wave at rest', inertia_factor(.true., 0.0d0, 0.0d0, 4), 0.0d0, 0.0d0, n_pass, n_fail)
    call assert_close('LPI below threshold', inertia_factor(.true., -0.4d0, 0.8d0, 4), 0.9375d0, 1.0d-12, n_pass, n_fail)
    call assert_close('LPI at threshold', inertia_factor(.true., 0.8d0, 0.8d0, 4), 0.0d0, 0.0d0, n_pass, n_fail)
    call assert_close('LPI above threshold', inertia_factor(.true., 1.0d0, 0.8d0, 4), 0.0d0, 0.0d0, n_pass, n_fail)
    call assert_close('lagged velocity, weighted flow', momentum_flux(10.d0, 14.d0, 5.d0, 1.2d0, 0.75d0), &
                      31.2d0, 1.0d-12, n_pass, n_fail)
    call assert_close('reverse flow momentum', momentum_flux(-10.d0, -14.d0, 5.d0, 1.2d0, 0.75d0), &
                      31.2d0, 1.0d-12, n_pass, n_fail)
  end subroutine test_momentum

  subroutine test_storage_and_inflows(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    type(sa_geom_t) :: sa
    type(sim_params_t) :: params
    type(hydro_bc_t), allocatable :: bcs(:)
    integer :: iu, nbc
    real(real64) :: curve(2,4), vol, area
    sa%vol_scale = 1000.0d0
    sa%avg_area = 0.02d0
    sa%min_elev = -5.0d0
    call sa_vol_area(sa, curve, -3.0d0, vol, area)
    call assert_close('small constant area volume', vol, 40.0d0, 1.d-12, n_pass, n_fail)
    sa%mode = 'Elev Vol RC'
    sa%v_start = 2
    sa%n_pts = 3
    curve = reshape([99.d0, 8.d0, 0.d0, -5.d0, 0.02d0, -4.d0, 2.d0, -2.d0], [2,4])
    call sa_vol_area(sa, curve, -5.0d0, vol, area)
    call assert_close('dry storage at curve minimum', vol, 0.d0, 0.d0, n_pass, n_fail)
    call assert_close('dry storage filling slope', area, 20.d0, 1.d-12, n_pass, n_fail)
    call sa_vol_area(sa, curve, -3.0d0, vol, area)
    call assert_close('storage volume interpolation', vol, 1010.d0, 1.d-10, n_pass, n_fail)
    call assert_close('area from storage slope', area, 990.d0, 1.d-10, n_pass, n_fail)
    call sa_vol_area(sa, curve, -1.0d0, vol, area)
    call assert_close('storage volume above last point', vol, 2990.d0, 1.d-10, n_pass, n_fail)

    allocate(bcs(MAX_BC))
    nbc = 1
    bcs(1)%kind = BC_FLOW_US
    bcs(1)%vals = [70.d0, 140.d0]
    open(newunit=iu, status='scratch', action='readwrite')
    write(iu,'(A)') 'Boundary Location=River,Reach,10,,,,,', 'Flow Hydrograph=2', &
        '     100     200', 'Flow Hydrograph QMult=0.7', &
        'Boundary Location=,,,,,Basin,,Inflow', 'Flow Hydrograph=2', &
        '     350     375', 'Flow Hydrograph QMult=15', &
        'Boundary Location=,,,,,Basin,,Level', 'Stage Hydrograph=1', '       3'
    rewind(iu)
    call parse_u_file(iu, params, bcs, nbc)
    close(iu)
    call assert_true('independent series in u file', nbc == 4, n_pass, n_fail)
    if (nbc /= 4) return
    call assert_close('workfile already scaled', bcs(1)%vals(2), 140.d0, 1.d-10, n_pass, n_fail)
    call assert_close('raw outlet scaled once', bcs(2)%vals(2), 140.d0, 1.d-10, n_pass, n_fail)
    call assert_close('raw 2D inflow scaled', bcs(3)%vals(2), 5625.d0, 1.d-10, n_pass, n_fail)
    call assert_close('stage unaffected by flow multiplier', bcs(4)%vals(1), 3.d0, 1.d-10, n_pass, n_fail)
  end subroutine test_storage_and_inflows

  ! ==========================================================================
  ! Group 5: 1D Weir Submergence, Gate Flow, and FHWA Culvert Control
  ! ==========================================================================
  subroutine test_1d_weir_gate_culvert(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    type(gate_grp_t) :: gg
    type(struct_conn_t) :: st
    real(real64) :: g, phi_u, sub0, sub1, sub2, q_free, q_sub, q_rev
    real(real64) :: q_g_weir, q_g_orif, q_g_sub, q_g_closed
    real(real64) :: q_c_inlet, q_c_orif, q_c_outlet, q_c_flap, q_c_exact

    write(*, '(A)') '[Group 5] 1D Weir Submergence, Gate Flow & FHWA Culvert Hydraulics'
    g = 32.174d0
    phi_u = 1.4859d0

    ! Broad-crested weir submergence curve
    sub0 = weir_submergence(0.50d0)
    sub1 = weir_submergence(0.88d0)
    sub2 = weir_submergence(0.98d0)
    call assert_close('weir_submergence unsubmerged (S=0.50) = 1.0', sub0, 1.0d0, 1.0d-12, n_pass, n_fail)
    call assert_true('weir_submergence monotonic drop (0.88 > 0.98 > 0)', sub1 < 1.0d0 .and. sub2 < sub1 .and. sub2 > 0.0d0, n_pass, n_fail)

    ! Weir free, submerged, and antisymmetric reverse flow
    q_free = weir_flow_sub(104.0d0, 100.0d0, 100.0d0, 3.0d0, 50.0d0)
    call assert_close('weir free flow = C*L*H^1.5 = 1200', q_free, 1200.0d0, 1.0d-9, n_pass, n_fail)
    q_sub  = weir_flow_sub(104.0d0, 103.6d0, 100.0d0, 3.0d0, 50.0d0)
    q_rev  = weir_flow_sub(103.6d0, 104.0d0, 100.0d0, 3.0d0, 50.0d0)
    call assert_true('weir submerged Q < Q_free', q_sub > 0.0d0 .and. q_sub < q_free, n_pass, n_fail)
    call assert_close('weir reverse flow antisymmetry', q_rev, -q_sub, 1.0d-9, n_pass, n_fail)

    ! Sluice/radial gate: weir when h1 <= b_eff, orifice against lintel when h1 > height even if b_open == height
    gg%openings = 1; gg%method = 0; gg%width = 10.0d0; gg%height = 5.0d0; gg%invert = 210.0d0
    gg%radial_cd = 0.6d0; gg%sluice_cd = 0.6d0; gg%orif_cd = 0.8d0; gg%weir_cd = 3.0d0
    gg%open_exp = 1.0d0; gg%head_exp = 0.5d0
    q_g_closed = gate_flow_sub(216.0d0, 211.0d0, gg, 0.0d0, g)
    call assert_close('closed gate Q = 0', q_g_closed, 0.0d0, 1.0d-12, n_pass, n_fail)
    q_g_weir = gate_flow_sub(212.0d0, 210.0d0, gg, 5.0d0, g)
    call assert_close('open gate weir regime (h1=2<=5) = 3*10*2^1.5', q_g_weir, 30.0d0 * sqrt(8.0d0), 1.0d-6, n_pass, n_fail)
    q_g_sub = gate_flow_sub(212.0d0, 211.8d0, gg, 5.0d0, g)
    call assert_close('raised gate uses broad-crested sill submergence', q_g_sub, &
         q_g_weir * weir_submergence(0.9d0), 1.0d-9, n_pass, n_fail)
    gg%ogee_sill = .true.
    gg%sill_design_head = 2.0d0
    q_g_sub = gate_flow_sub(211.8d0, 212.0d0, gg, 5.0d0, g)
    call assert_close('reverse flow across ogee gate sill', q_g_sub, &
         -q_g_weir * ogee_weir_factor(2.0d0, 1.8d0, 2.0d0), 1.0d-9, n_pass, n_fail)
    gg%ogee_sill = .false.
    q_g_weir = 30.d0 * 4.5d0**1.5d0
    q_g_orif = 24.d0 * sqrt(2.d0*g*2.5d0)
    call assert_close('gate transition midpoint H/B=1.125', gate_flow_sub(214.5d0,210.d0,gg,4.d0,g), &
         0.5d0*(q_g_weir+q_g_orif), 1.d-9, n_pass, n_fail)
    call assert_close('gate transition reverse flow', gate_flow_sub(210.d0,214.5d0,gg,4.d0,g), &
         -0.5d0*(q_g_weir+q_g_orif), 1.d-9, n_pass, n_fail)
    q_g_orif = gate_flow_sub(217.0d0, 210.0d0, gg, 5.0d0, g)
    call assert_close('fully-open gate lintel orifice (h1=7>5)', q_g_orif, &
         0.6d0 * 10.0d0 * 5.0d0 * sqrt(2.0d0 * g * (7.0d0 - 2.5d0)), 1.0d-6, n_pass, n_fail)
    q_g_sub  = gate_flow_sub(217.0d0, 216.0d0, gg, 5.0d0, g)
    call assert_true('submerged gate orifice Q < free orifice Q', q_g_sub > 0.0d0 .and. q_g_sub < q_g_orif, n_pass, n_fail)

    ! Box culvert: unsubmerged critical-flow inlet control, submerged FHWA orifice, outlet control & flap gate
    st%has_pt = .false.; st%culv_shape = 2; st%culv_nbar = 1
    st%culv_rise = 5.0d0; st%culv_span = 10.0d0; st%culv_len = 50.0d0
    st%culv_mann = 0.015d0; st%culv_ke = 0.5d0; st%culv_kx = 1.0d0
    st%culv_z_us = 100.0d0; st%culv_z_ds = 99.5d0; st%flap_gates = 0
    ! Unsubmerged box inlet control: E_c = y_c + (1+ke)*y_c/2 = 1.75*y_c = hu = 3.5 -> y_c = 2.0 ft
    q_c_inlet = culvert_flow_sub(103.5d0, 99.5d0, st, g, phi_u)
    q_c_exact = (10.0d0 * 2.0d0) * sqrt(g * 2.0d0)
    call assert_close('box culvert unsubmerged critical inlet control', q_c_inlet, q_c_exact, 1.0d0, n_pass, n_fail)

    ! Submerged FHWA orifice inlet control (hu = 8.0 > 1.25*rise = 6.25, free outlet)
    q_c_orif = culvert_flow_sub(108.0d0, 99.5d0, st, g, phi_u)
    call assert_true('box culvert submerged inlet > unsubmerged', q_c_orif > q_c_inlet, n_pass, n_fail)

    ! Outlet control with high tailwater reduces discharge below inlet control
    q_c_outlet = culvert_flow_sub(108.0d0, 107.0d0, st, g, phi_u)
    call assert_true('box culvert submerged outlet control < free inlet', q_c_outlet > 0.0d0 .and. q_c_outlet < q_c_orif, n_pass, n_fail)

    ! Flap gate blocks reverse flow
    st%flap_gates = 1
    q_c_flap = culvert_flow_sub(101.0d0, 105.0d0, st, g, phi_u)
    call assert_close('culvert flap gate blocks reverse flow', q_c_flap, 0.0d0, 1.0d-12, n_pass, n_fail)
    st%flap_gates = 2
    q_c_flap = culvert_flow_sub(101.0d0, 105.0d0, st, g, phi_u)
    call assert_true('opposite flap allows reverse flow', q_c_flap < 0.0d0, n_pass, n_fail)
    q_c_flap = culvert_flow_sub(105.0d0, 101.0d0, st, g, phi_u)
    call assert_close('opposite flap blocks forward flow', q_c_flap, 0.0d0, 1.0d-12, n_pass, n_fail)
  end subroutine test_1d_weir_gate_culvert

  ! ==========================================================================
  ! Group 6: Pipe Conduit Geometry (Preissmann Slot) & Surface Inlet Capture
  ! ==========================================================================
  subroutine test_pipe_and_inlet_hydraulics(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    real(real64), parameter :: PI = 3.141592653589793d0
    real(real64) :: D, W, a_full, b_slot, phi_u, mann, g
    real(real64) :: area, top_w, conv_k, exp_a, exp_k
    real(real64) :: q_inl, dq_dz, exp_q, exp_dq

    write(*, '(A)') '[Group 6] Pipe Conduit Geometry (Preissmann Slot) & Surface Inlet Capture'
    phi_u = 1.4859d0
    mann  = 0.013d0
    g     = 32.174d0

    ! Circular pipe D = 4 ft, half-full (y = 2 ft)
    D = 4.0d0; W = 4.0d0; a_full = 0.25d0 * PI * D * D; b_slot = 0.015d0 * D
    call pipe_geom_props(.true., D, W, 2.0d0, a_full, b_slot, phi_u, mann, area, top_w, conv_k)
    exp_a = 0.5d0 * a_full
    exp_k = (phi_u / mann) * exp_a * ((D / 4.0d0) ** 0.6666667d0)
    call assert_close('circular half-full area = pi*D^2/8', area, exp_a, 1.0d-9, n_pass, n_fail)
    call assert_close('circular half-full top width = D', top_w, D, 1.0d-9, n_pass, n_fail)
    call assert_close('circular half-full conveyance K', conv_k, exp_k, 1.0d-4, n_pass, n_fail)

    ! Circular pipe surcharged via Preissmann slot (y = 6 ft = D + 2 ft)
    call pipe_geom_props(.true., D, W, 6.0d0, a_full, b_slot, phi_u, mann, area, top_w, conv_k)
    call assert_close('Preissmann slot surcharged area', area, a_full + b_slot * 2.0d0, 1.0d-9, n_pass, n_fail)
    call assert_close('Preissmann slot top width = b_slot', top_w, b_slot, 1.0d-12, n_pass, n_fail)

    ! Rectangular box conduit (D = 3 ft, W = 5 ft, y = 2 ft)
    call pipe_geom_props(.false., 3.0d0, 5.0d0, 2.0d0, 15.0d0, 0.075d0, phi_u, mann, area, top_w, conv_k)
    call assert_close('box conduit area = 10', area, 10.0d0, 1.0d-9, n_pass, n_fail)
    call assert_close('box conduit top width = 5', top_w, 5.0d0, 1.0d-9, n_pass, n_fail)

    ! Surface inlet capture (weir vs orifice regime + surcharge-only guard)
    call clear_pipe_2d_coupling()
    p2d_active = .true.; p2d_n_nodes = 1; p2d_n_conn = 1
    allocate(p2d_conn_node(1), p2d_conn_area(1), p2d_conn_cell(1))
    allocate(p2d_has_top(1), p2d_top_surch(1), p2d_has_side(1), p2d_side_surch(1))
    allocate(p2d_top_el(1), p2d_top_oa(1), p2d_top_ocd(1), p2d_top_wl(1), p2d_top_wcd(1))
    allocate(p2d_side_el(1), p2d_side_rise(1), p2d_side_span(1), p2d_side_ocd(1), p2d_side_wcd(1))
    p2d_conn_node(1) = 1; p2d_conn_area(1) = 1; p2d_conn_cell(1) = 1
    p2d_has_top(1) = .true.; p2d_top_surch(1) = .false.
    p2d_has_side(1) = .false.; p2d_side_surch(1) = .false.
    p2d_top_el(1) = 50.0d0; p2d_top_oa(1) = 1.0d0; p2d_top_ocd(1) = 0.67d0
    p2d_top_wl(1) = 3.0d0; p2d_top_wcd(1) = 3.3d0

    ! Below inlet elevation -> 0 capture
    call eval_pipe_inlet_capture(1, 49.9d0, g, q_inl, dq_dz)
    call assert_close('dry surface inlet Q = 0', q_inl, 0.0d0, 1.0d-12, n_pass, n_fail)

    ! Shallow depth (h = 0.25 ft) -> weir control (qw = 3.3*3*0.125 = 1.2375 < qo = 2.687)
    call eval_pipe_inlet_capture(1, 50.25d0, g, q_inl, dq_dz)
    exp_q  = 3.3d0 * 3.0d0 * (0.25d0 ** 1.5d0)
    exp_dq = 1.5d0 * exp_q / 0.25d0
    call assert_close('inlet weir regime Q', q_inl, exp_q, 1.0d-9, n_pass, n_fail)
    call assert_close('inlet weir regime dQ/dz', dq_dz, exp_dq, 1.0d-9, n_pass, n_fail)

    ! Deep ponding (h = 2.0 ft) -> orifice control (qo = 0.67*1*sqrt(4*g) = 7.60 < qw = 28.0)
    call eval_pipe_inlet_capture(1, 52.0d0, g, q_inl, dq_dz)
    exp_q  = 0.67d0 * 1.0d0 * sqrt(2.0d0 * g * 2.0d0)
    exp_dq = 0.5d0 * exp_q / 2.0d0
    call assert_close('inlet orifice regime Q', q_inl, exp_q, 1.0d-9, n_pass, n_fail)
    call assert_close('inlet orifice regime dQ/dz', dq_dz, exp_dq, 1.0d-9, n_pass, n_fail)

    ! Surcharge-only flag blocks surface capture
    p2d_top_surch(1) = .true.
    call eval_pipe_inlet_capture(1, 52.0d0, g, q_inl, dq_dz)
    call assert_close('surcharge-only inlet blocks inflow', q_inl, 0.0d0, 1.0d-12, n_pass, n_fail)
    call clear_pipe_2d_coupling()
  end subroutine test_pipe_and_inlet_hydraulics

  ! ==========================================================================
  ! Group 7: 2D SWE-ELM Eddy Viscosity, Semi-Lagrangian Advection & LSQ Fields
  ! ==========================================================================
  subroutine test_2d_swe_elm_kernels(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    real(real64) :: nu_par, nu_smag, nu_comb, nu_cap, nu_zero
    real(real64) :: ub_uni, ub_up, ub_tvd, ub_cfl, ub_zero
    integer(int32) :: info(2,2), edges(2,4), cells(2,3), ends(2,3)
    integer(int32) :: corners(2,4), neighbors(3)
    real(real64) :: weights(3)
    real(real64) :: xy(2,6), normals(3,3), face_vel(2,3), vertex_vel(2,6), path_nodes(2,6), departure
    ! 1-cell Cartesian stencil for velocity reconstruction (4 faces, unit normals)
    integer(c_int32_t) :: fc1(2, 4)
    real(real64) :: fn1(3, 4), uf1(4), cmin1(5), z1(5), vinvm1(3, 1), uc1(1), vc1(1)
    ! 5-cell cross stencil for velocity gradient recovery (center=1, E=2, W=3, N=4, S=5)
    integer(c_int32_t) :: fc5(2, 4)
    logical :: is_int5(4)
    real(real64) :: xy5(2, 5), cmin5(5), z5(5), uc5(5), vc5(5), ginvm5(3, 5), gu5(2, 5), gv5(2, 5)
    real(real64) :: d_step, sxx, syy, det
    integer :: i

    write(*, '(A)') '[Group 7] 2D SWE-ELM Eddy Viscosity, Advection & LSQ Velocity/Gradient Kernels'

    ! Eddy viscosity: parabolic, Smagorinsky shear, combined extensional strain, cap, zero
    nu_par = swe_elm_eddy_visc(0.5d0, 2.0d0, 10.0d0, 1.0d0, 0.3d0, 0.0d0, 0.0d0, 0.0d0, 0.0d0, 0.0d0)
    call assert_close('SWE-ELM pure parabolic nu_t = D_L*u_*h = 0.30', nu_par, 0.30d0, 1.0d-12, n_pass, n_fail)

    nu_smag = swe_elm_eddy_visc(0.0d0, 2.0d0, 10.0d0, 1.0d0, 0.0d0, 0.1d0, 0.0d0, 2.0d0, 0.0d0, 0.0d0)
    call assert_close('SWE-ELM pure Smagorinsky shear nu_t = (0.1*10)^2 * 2 = 2.0', nu_smag, 2.0d0, 1.0d-12, n_pass, n_fail)

    nu_comb = swe_elm_eddy_visc(0.4d0, 2.5d0, 10.0d0, 1.0d0, 0.3d0, 0.05d0, 1.0d0, 0.0d0, 0.0d0, -1.0d0)
    ! parabolic = 0.3*0.4*2.5 = 0.30; |S| = sqrt(2 + 2) = 2.0; smag = (0.5)^2 * 2.0 = 0.50 -> 0.80
    call assert_close('SWE-ELM combined parabolic+Smagorinsky nu_t = 0.80', nu_comb, 0.80d0, 1.0d-12, n_pass, n_fail)

    nu_cap = swe_elm_eddy_visc(100.0d0, 50.0d0, 10.0d0, 2.0d0, 1.0d0, 0.5d0, 5.0d0, 5.0d0, 5.0d0, 5.0d0)
    call assert_close('SWE-ELM eddy viscosity stability cap 0.20*dx^2/dt = 10.0', nu_cap, 10.0d0, 1.0d-12, n_pass, n_fail)

    nu_zero = swe_elm_eddy_visc(0.0d0, 0.0d0, 10.0d0, 1.0d0, 0.3d0, 0.05d0, 0.0d0, 0.0d0, 0.0d0, 0.0d0)
    call assert_close('SWE-ELM zero velocity/strain nu_t = 0', nu_zero, 0.0d0, 1.0d-12, n_pass, n_fail)

    ! Semi-Lagrangian backtracked face advection
    ub_uni = swe_elm_advect_face(2.0d0, 0.5d0, 1.0d0, 0.0d0, 10.0d0, 1.0d0, &
                                 2.0d0, 0.5d0, 2.0d0, 0.5d0, 0.0d0, 0.0d0, 0.0d0, 0.0d0)
    call assert_close('SWE-ELM advection uniform flow invariance', ub_uni, 2.0d0, 1.0d-12, n_pass, n_fail)

    ub_up = swe_elm_advect_face(2.0d0, 0.0d0, 1.0d0, 0.0d0, 10.0d0, 1.0d0, &
                                1.5d0, 0.0d0, 2.5d0, 0.0d0, 0.1d0, 0.0d0, 0.0d0, 0.0d0)
    ! u_b = 2.0 - 1.0 * (2.0 * 0.1) = 1.8 within [1.5, 2.5]
    call assert_close('SWE-ELM longitudinal upwind advection = 1.8', ub_up, 1.8d0, 1.0d-12, n_pass, n_fail)

    ub_tvd = swe_elm_advect_face(2.0d0, 0.0d0, 1.0d0, 0.0d0, 10.0d0, 1.0d0, &
                                 1.5d0, 0.0d0, 2.5d0, 0.0d0, 5.0d0, 0.0d0, 0.0d0, 0.0d0)
    call assert_close('SWE-ELM TVD clamp prevents undershoot below 1.5', ub_tvd, 1.5d0, 1.0d-12, n_pass, n_fail)

    ub_cfl = swe_elm_advect_face(5.0d0, 0.0d0, 1.0d0, 0.0d0, 10.0d0, 10.0d0, &
                                 0.0d0, 0.0d0, 6.0d0, 0.0d0, 0.2d0, 0.0d0, 0.0d0, 0.0d0)
    ! dt_eff = min(10, 10/5) = 2.0 -> u_b = 5.0 - 2.0 * (5.0 * 0.2) = 3.0
    call assert_close('SWE-ELM Courant > 1 dt_eff clamping = 3.0', ub_cfl, 3.0d0, 1.0d-12, n_pass, n_fail)

    ub_zero = swe_elm_advect_face(0.0d0, 0.0d0, 1.0d0, 0.0d0, 10.0d0, 1.0d0, &
                                  0.0d0, 0.0d0, 0.0d0, 0.0d0, 1.0d0, 1.0d0, 1.0d0, 1.0d0)
    call assert_close('SWE-ELM stagnant face advection = 0', ub_zero, 0.0d0, 1.0d-12, n_pass, n_fail)

    ! Two unit-width cells, starting each segment at 1 m/s.
    info = reshape([0,2, 2,2], shape(info))
    edges = reshape([0,-1, 1,1, 1,-1, 2,1], shape(edges))
    cells = reshape([2,0, 0,1, 1,3], shape(cells))
    ends = reshape([1,2, 3,4, 5,6], shape(ends))
    do i = 1, 3
      xy(:,2*i-1) = [real(i-1,real64), 0.0d0]
      xy(:,2*i) = [real(i-1,real64), 1.0d0]
      normals(:,i) = [1.0d0, 0.0d0, 1.0d0]
    end do
    vertex_vel = 0.0d0
    face_vel = 0.0d0
    face_vel(1,:) = [0.5d0, 1.0d0, 1.0d0]
    departure = trace_elm_face(3, 1.5d0, 2, info, edges, cells, ends, xy, normals, face_vel, vertex_vel)
    call assert_close('SWE-ELM partial second crossing', departure, 0.75d0, 1.0d-12, n_pass, n_fail)
    departure = trace_elm_face(3, 7.0d0/3.0d0, 2, info, edges, cells, ends, xy, normals, face_vel, vertex_vel)
    call assert_close('SWE-ELM two-cell upstream trace', departure, 0.5d0, 1.0d-12, n_pass, n_fail)
    ! A 0.5 m/s trajectory covers 1.5 cells in 3 s, independently of the
    ! old transported velocities at the two face midpoints.
    path_nodes = 0.0d0
    path_nodes(1,:) = 0.5d0
    departure = trace_elm_face(3, 3.0d0, 2, info, edges, cells, ends, xy, normals, face_vel, vertex_vel, path_nodes)
    call assert_close('SWE-ELM time-centered path', departure, 0.75d0, 1.0d-12, n_pass, n_fail)
    face_vel(1,:) = [-1.0d0, -1.0d0, -0.5d0]
    departure = trace_elm_face(1, 3.0d0, 2, info, edges, cells, ends, xy, normals, face_vel, vertex_vel)
    call assert_close('SWE-ELM reverse flow stops at boundary', departure, -0.5d0, 1.0d-12, n_pass, n_fail)

    ! Starting at (1,0.5), reach the wall at (0,0.25) after one second.
    ! The remaining half second takes the departure point to (0,0.125).
    path_nodes(1,:) = 1.d0
    path_nodes(1,1:2) = 0.d0
    path_nodes(2,:) = 0.25d0
    face_vel(1,1) = 0.5d0
    departure = trace_elm_face(2, 1.5d0, 2, info, edges, cells, ends, xy, normals, face_vel, vertex_vel, path_nodes)
    call assert_close('SWE-ELM tangent travel along wall', departure, 0.125d0, 1.d-12, n_pass, n_fail)
    departure = trace_elm_face(2, 3.d0, 2, info, edges, cells, ends, xy, normals, face_vel, vertex_vel, path_nodes)
    call assert_close('SWE-ELM stops at wall endpoint', departure, 0.d0, 1.d-12, n_pass, n_fail)

    ! Cell velocity LSQ reconstruction on regular square cell (4 faces of length L=10)
    ! sum(L * nx^2) = 20, sum(L * ny^2) = 20, sum(L * nx*ny) = 0 -> invm = [1/20, 0, 1/20]
    fc1(:, 1) = [0_c_int32_t, 1_c_int32_t]; fn1(:, 1) = [ 1.0d0,  0.0d0, 10.0d0]; uf1(1) =  2.50d0
    fc1(:, 2) = [0_c_int32_t, 2_c_int32_t]; fn1(:, 2) = [-1.0d0,  0.0d0, 10.0d0]; uf1(2) = -2.50d0
    fc1(:, 3) = [0_c_int32_t, 3_c_int32_t]; fn1(:, 3) = [ 0.0d0,  1.0d0, 10.0d0]; uf1(3) = -1.25d0
    fc1(:, 4) = [0_c_int32_t, 4_c_int32_t]; fn1(:, 4) = [ 0.0d0, -1.0d0, 10.0d0]; uf1(4) =  1.25d0
    vinvm1(:, 1) = [0.05d0, 0.0d0, 0.05d0]
    cmin1 = 0.0d0; z1 = 2.0d0
    call reconstruct_2d_cell_vel(1, 5, 4, fc1, fn1, uf1, cmin1, z1, vinvm1, uc1, vc1)
    call assert_close('reconstruct_2d_cell_vel uniform u = 2.50', uc1(1),  2.50d0, 1.0d-12, n_pass, n_fail)
    call assert_close('reconstruct_2d_cell_vel uniform v = -1.25', vc1(1), -1.25d0, 1.0d-12, n_pass, n_fail)

    ! The opposite edge is oblique and has an unrelated velocity. A local
    ! tangential reconstruction must use only the edges sharing a vertex.
    info(:,1) = [0,4]
    edges(1,:) = [3,1,0,2]
    corners = reshape([1,2, 3,4, 2,3, 4,1],shape(corners))
    fn1(1:2,2) = [-0.8d0,0.6d0]
    uf1(2) = 9.0d0
    call tangent_stencil(1, 1, info, edges, corners, fn1, neighbors, weights)
    call assert_close('Tangential velocity excludes opposite face', dot_product(weights,uf1(neighbors)), &
                      -1.25d0, 1.0d-12, n_pass, n_fail)
    fn1(1:2,3) = [0.6d0,0.8d0]
    uf1(3) = 0.5d0
    call tangent_stencil(1, 1, info, edges, corners, fn1, neighbors, weights)
    call assert_close('Oblique neighbor retains uniform vector', dot_product(weights,uf1(neighbors)), &
                      -1.25d0, 1.0d-12, n_pass, n_fail)
    fn1(1:2,3) = [1.0d0,0.0d0]
    fn1(1:2,4) = [-1.0d0,0.0d0]
    call tangent_stencil(1, 1, info, edges, corners, fn1, neighbors, weights)
    call assert_close('Collinear normals have no resolved tangent', sum(abs(weights)), 0.0d0, 1.0d-12, n_pass, n_fail)

    ! Dry cell returns exact zero velocity
    z1(1) = 0.0d0
    call reconstruct_2d_cell_vel(1, 5, 4, fc1, fn1, uf1, cmin1, z1, vinvm1, uc1, vc1)
    call assert_close('reconstruct_2d_cell_vel dry cell zero', hypot(uc1(1), vc1(1)), 0.0d0, 1.0d-12, n_pass, n_fail)

    ! LSQ velocity gradient tensor recovery on 5-cell cross stencil (exact linear shear field)
    d_step = 10.0d0
    xy5(:, 1) = [ 0.0d0,  0.0d0]
    xy5(:, 2) = [ d_step, 0.0d0]
    xy5(:, 3) = [-d_step, 0.0d0]
    xy5(:, 4) = [ 0.0d0,  d_step]
    xy5(:, 5) = [ 0.0d0, -d_step]
    fc5(:, 1) = [0_c_int32_t, 1_c_int32_t]
    fc5(:, 2) = [0_c_int32_t, 2_c_int32_t]
    fc5(:, 3) = [0_c_int32_t, 3_c_int32_t]
    fc5(:, 4) = [0_c_int32_t, 4_c_int32_t]
    is_int5 = .true.; cmin5 = 0.0d0; z5 = 2.0d0
    do i = 1, 5
      uc5(i) = 1.0d0 + 0.5d0 * xy5(1, i) - 0.2d0 * xy5(2, i)
      vc5(i) = 0.5d0 + 0.3d0 * xy5(1, i) + 0.4d0 * xy5(2, i)
    end do
    ! Normal matrix at center cell 1: sum(dx^2) = 2*d_step^2 = 200, sum(dy^2) = 200, sum(dx*dy) = 0
    ginvm5 = 0.0d0
    sxx = 2.0d0 * d_step * d_step; syy = sxx; det = sxx * syy
    ginvm5(:, 1) = [syy / det, 0.0d0, sxx / det]
    call compute_2d_vel_grad(5, 5, 4, fc5, is_int5, xy5, cmin5, z5, uc5, vc5, ginvm5, gu5, gv5)
    call assert_close('compute_2d_vel_grad exact du/dx = 0.5', gu5(1, 1),  0.5d0, 1.0d-12, n_pass, n_fail)
    call assert_close('compute_2d_vel_grad exact du/dy = -0.2', gu5(2, 1), -0.2d0, 1.0d-12, n_pass, n_fail)
    call assert_close('compute_2d_vel_grad exact dv/dx = 0.3', gv5(1, 1),  0.3d0, 1.0d-12, n_pass, n_fail)
    call assert_close('compute_2d_vel_grad exact dv/dy = 0.4', gv5(2, 1),  0.4d0, 1.0d-12, n_pass, n_fail)
  end subroutine test_2d_swe_elm_kernels

  ! ==========================================================================
  ! Group 8: 1D Ogee Spillway Curve & Multi-Cell Lateral Structure Distribution
  ! ==========================================================================
  subroutine test_1d_ogee_and_lateral_multicell(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    type(gate_grp_t) :: gates(1)
    real(real64) :: f_des, f_low, f_hi, f_sub, f_full
    type(xs_geom_t) :: xs(4)
    type(struct_conn_t) :: st
    type(culv_grp_t) :: cgs(1)
    real(real64) :: zv(4), prof_sta(2), prof_elev(2)
    real(real64) :: q1, q2, q3, q_tot, q_weir_exp, q_culv_exp, g, phi_u

    write(*, '(A)') '[Group 8] 1D Ogee Spillway & Multi-Cell Lateral Structure Distribution'
    g = 32.174d0; phi_u = 1.4859d0

    ! USACE HDC Ogee factor: design head, low head, high head, submerged, full submergence
    f_des  = ogee_weir_factor(5.0d0, 0.0d0, 5.0d0)
    f_low  = ogee_weir_factor(1.25d0, 0.0d0, 5.0d0)
    f_hi   = ogee_weir_factor(7.5d0, 0.0d0, 5.0d0)
    f_sub  = ogee_weir_factor(5.0d0, 4.25d0, 5.0d0)
    f_full = ogee_weir_factor(5.0d0, 4.9995d0, 5.0d0)
    call assert_close('ogee_weir_factor at design head H=Hd = 1.0', f_des, 1.0d0, 1.0d-12, n_pass, n_fail)
    call assert_close('ogee_weir_factor low head (H=0.25*Hd)', f_low, 0.80d0 + 0.20d0 * (0.25d0 ** 0.55d0), 1.0d-12, n_pass, n_fail)
    call assert_true('ogee_weir_factor above design head in (1.0, 1.06]', f_hi > 1.0d0 .and. f_hi <= 1.06d0, n_pass, n_fail)
    call assert_true('ogee_weir_factor submerged (S=0.85) reduced in (0.5, 0.9)', f_sub > 0.5d0 .and. f_sub < 0.9d0, n_pass, n_fail)
    call assert_true('ogee_weir_factor near-full submergence -> 0', f_full < 0.05d0 .and. f_full >= 0.0d0, n_pass, n_fail)

    ! Multi-cell lateral weir (L=250 ft, hw_dist=10 ft) + culvert at sta=150 ft (d_culv=160 ft -> cell 2)
    xs(:)%len_ch = 100.0d0
    zv = 112.0d0
    st%kind = 2; st%xs_us = 1; st%xs_end = 3; st%sa_idx = 1
    st%hw_dist = 10.0d0; st%weir_len = 250.0d0; st%weir_coef = 2.0d0; st%weir_elev = 110.0d0
    st%prof_start = 1; st%prof_cnt = 2; st%prof_min_z = 110.0d0; st%has_pt = .false.
    prof_sta = [0.0d0, 250.0d0]; prof_elev = [110.0d0, 110.0d0]
    cgs(1)%str_idx = 1; cgs(1)%shape = 1; cgs(1)%nbar = 1; cgs(1)%flap_gates = 0
    cgs(1)%rise = 4.0d0; cgs(1)%span = 4.0d0; cgs(1)%len = 20.0d0; cgs(1)%mann = 0.015d0
    cgs(1)%ke = 0.5d0; cgs(1)%kx = 1.0d0; cgs(1)%z_us = 104.0d0; cgs(1)%z_ds = 103.5d0
    cgs(1)%sta = 150.0d0

    q1 = lateral_struct_cell_q(1, st, 1, xs, zv, 105.0d0, prof_sta, prof_elev, cgs, 1, g, phi_u)
    q2 = lateral_struct_cell_q(2, st, 1, xs, zv, 105.0d0, prof_sta, prof_elev, cgs, 1, g, phi_u)
    q3 = lateral_struct_cell_q(3, st, 1, xs, zv, 105.0d0, prof_sta, prof_elev, cgs, 1, g, phi_u)
    ! Weir exact per cell: cell 1 gets [10,100]=90 ft, cell 2 gets [100,200]=100 ft + culvert, cell 3 gets [200,260]=60 ft
    q_weir_exp = 2.0d0 * 250.0d0 * (2.0d0 ** 1.5d0)
    call assert_close('lateral multi-cell cell 1 gets 90ft weir only', q1, 2.0d0 * 90.0d0 * (2.0d0 ** 1.5d0), 1.0d-6, n_pass, n_fail)
    call assert_close('lateral multi-cell cell 3 gets 60ft weir only', q3, 2.0d0 * 60.0d0 * (2.0d0 ** 1.5d0), 1.0d-6, n_pass, n_fail)
    ! Check culvert sits strictly in cell 2 and total Q = exact weir + exact culvert
    st%culv_shape = 1; st%culv_nbar = 1; st%culv_rise = 4.0d0; st%culv_span = 4.0d0
    st%culv_len = 20.0d0; st%culv_mann = 0.015d0; st%culv_ke = 0.5d0; st%culv_kx = 1.0d0
    st%culv_z_us = 104.0d0; st%culv_z_ds = 103.5d0; st%flap_gates = 0
    q_culv_exp = culvert_flow_sub(112.0d0, 105.0d0, st, g, phi_u)
    q_tot = q1 + q2 + q3
    call assert_close('lateral multi-cell cell 2 gets 100ft weir + culvert', &
         q2, 2.0d0 * 100.0d0 * (2.0d0 ** 1.5d0) + q_culv_exp, 1.0d-6, n_pass, n_fail)
    call assert_close('lateral multi-cell sum conserves exact total weir+culvert Q', &
         q_tot, q_weir_exp + q_culv_exp, 1.0d-6, n_pass, n_fail)
    ! One opening at the shared boundary, one in the third cell.
    gates(1)%str_idx = 1
    gates(1)%openings = 2
    gates(1)%width = 3.0d0
    gates(1)%height = 5.0d0
    gates(1)%invert = 100.0d0
    gates(1)%use_ctrl_open = .true.
    gates(1)%ctrl_open = 1.0d0
    gates(1)%centers = [90.0d0, 220.0d0]
    q_tot = gate_flow_sub(112.0d0, 105.0d0, gates(1), 1.0d0, g)
    call assert_true('scheduled lateral gates pass flow', q_tot > 0.d0, n_pass, n_fail)
    call assert_close('shared boundary is not counted in preceding cell', &
         lateral_struct_cell_q(1, st, 1, xs, zv, 105.d0, prof_sta, prof_elev, cgs, 1, g, phi_u, gates), &
         q1, 1.d-8, n_pass, n_fail)
    call assert_close('gate center on river cell boundary', &
         lateral_struct_cell_q(2, st, 1, xs, zv, 105.d0, prof_sta, prof_elev, cgs, 1, g, phi_u, gates), &
         q2 + 0.5d0*q_tot, 1.d-8, n_pass, n_fail)
    call assert_close('second gate shares discharge without duplicating group', &
         lateral_struct_cell_q(3, st, 1, xs, zv, 105.d0, prof_sta, prof_elev, cgs, 1, g, phi_u, gates), &
         q3 + 0.5d0*q_tot, 1.d-8, n_pass, n_fail)
    gates(1)%ctrl_open = 0.d0
    call assert_close('closed gate preserves weir and culvert', &
         lateral_struct_cell_q(2, st, 1, xs, zv, 105.d0, prof_sta, prof_elev, cgs, 1, g, phi_u, gates), &
         q2, 1.d-8, n_pass, n_fail)
  end subroutine test_1d_ogee_and_lateral_multicell

  ! ==========================================================================
  ! Group 9: Pipe Sub-Segment Flux, Tridiagonal Condensation & Side Inlet
  ! ==========================================================================
  subroutine test_pipe_tables(n_pass, n_fail)
    integer(int32), intent(inout) :: n_pass, n_fail
    type(pipe_table_t) :: storage, section
    real(real64) :: v, slope, coef

    allocate(storage%ranges(2,1), storage%values(2,4), storage%elevation(1))
    storage%ranges(:,1) = [1,3]
    storage%elevation(1) = -2.d0
    storage%values = reshape([0.d0,0.d0, 0.d0,0.d0, 4.d0,1.d0, 14.d0,3.d0], [2,4])
    call pipe_storage(storage, 1, -3.d0, 2.d0, v, slope)
    call assert_close('Pipe storage below invert', v, 0.d0, 1.d-12, n_pass, n_fail)
    call assert_close('Dry pipe uses initial storage slope', slope, 4.d0, 1.d-12, n_pass, n_fail)
    call pipe_storage(storage, 1, 0.d0, 2.d0, v, slope)
    call assert_close('Pipe storage at negative datum', v, 9.d0, 1.d-12, n_pass, n_fail)
    call assert_close('Pipe storage slope within interval', slope, 5.d0, 1.d-12, n_pass, n_fail)
    call pipe_storage(storage, 1, 1.5d0, 2.d0, v, slope)
    call assert_close('Surcharge storage above last knot', v, 15.d0, 1.d-12, n_pass, n_fail)
    call assert_close('Surcharge storage slope', slope, 2.d0, 1.d-12, n_pass, n_fail)

    allocate(section%ranges(2,1), section%values(4,2), section%elevation(1))
    section%ranges(:,1) = [0,2]
    section%elevation(1) = 10.d0
    section%values(:,1) = [0.d0,0.d0,0.d0,0.05d0]
    section%values(:,2) = [1.d0,2.d0,2.d0,0.05d0]
    coef = pipe_conductance(section, 1, 10.d0, 9.d0, 2.d0, 0.05d0, 1.d0, 0.d0, 100.d0, 9.81d0)
    call assert_close('Dry pipe section blocks flow', coef, 0.d0, 1.d-12, n_pass, n_fail)
    coef = pipe_conductance(section, 1, 11.d0, 10.d0, 2.d0, 0.05d0, 1.d0, 0.d0, 100.d0, 9.81d0)
    call assert_close('Pipe Manning slope and distance', coef, 4.d0, 1.d-12, n_pass, n_fail)
    coef = pipe_conductance(section, 1, 10.d0, 11.d0, 2.d0, 0.05d0, 1.d0, 1.d0, 100.d0, 10.d0)
    call assert_close('Reversed pipe flow with minor loss', coef, sqrt(1.d0/0.075d0), 1.d-12, n_pass, n_fail)
  end subroutine test_pipe_tables

  subroutine test_pipe_segment_and_condensation(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    real(real64), parameter :: PI = 3.141592653589793d0
    real(real64) :: D, a_full, b_slot, phi_u, mann, g, dt, dx
    real(real64) :: q_dry, c_dry, q_flap, c_flap, q_fwd, c_fwd, q_rev, c_rev
    real(real64) :: diag3(3), offc4(4), rhs3(3), xr3(3), xu3(3), xv3(3), c_eff, res_m
    real(real64) :: q_side, dq_side, exp_qs

    write(*, '(A)') '[Group 9] Pipe Sub-Segment Momentum, Tridiagonal Condensation & Side Inlet'
    D = 4.0d0; a_full = 0.25d0 * PI * D * D; b_slot = 0.015d0 * D
    phi_u = 1.4859d0; mann = 0.015d0; g = 32.174d0; dt = 10.0d0; dx = 100.0d0

    ! Dry upstream node blocks outflow
    call pipe_segment_flux(.true., D, D, a_full, b_slot, phi_u, mann, 0.5d0, dx, g, dt, &
         .false., 10.0d0, 9.0d0, 10.0d0, 9.0d0, 0.0d0, q_dry, c_dry)
    call assert_close('pipe_segment_flux dry node Q = 0', q_dry, 0.0d0, 1.0d-12, n_pass, n_fail)

    ! Flap gate blocks reverse flow
    call pipe_segment_flux(.true., D, D, a_full, b_slot, phi_u, mann, 0.5d0, dx, g, dt, &
         .true., 10.0d0, 10.0d0, 11.0d0, 13.0d0, 0.0d0, q_flap, c_flap)
    call assert_close('pipe_segment_flux flap gate blocks backflow', q_flap, 0.0d0, 1.0d-12, n_pass, n_fail)

    ! Forward & reverse antisymmetry on horizontal wet pipe
    call pipe_segment_flux(.true., D, D, a_full, b_slot, phi_u, mann, 0.5d0, dx, g, dt, &
         .false., 10.0d0, 10.0d0, 13.0d0, 11.5d0, 0.0d0, q_fwd, c_fwd)
    call pipe_segment_flux(.true., D, D, a_full, b_slot, phi_u, mann, 0.5d0, dx, g, dt, &
         .false., 10.0d0, 10.0d0, 11.5d0, 13.0d0, 0.0d0, q_rev, c_rev)
    call assert_true('pipe_segment_flux positive Q and positive conductance', q_fwd > 0.0d0 .and. c_fwd > 0.0d0, n_pass, n_fail)
    call assert_close('pipe_segment_flux horizontal antisymmetry', q_rev, -q_fwd, 1.0d-10, n_pass, n_fail)

    ! Tridiagonal static condensation: 4 equal segments (k_int=3, c=4.0, S=0) -> C_eff = 4/4 = 1.0
    offc4 = [4.0d0, 4.0d0, 4.0d0, 4.0d0]
    diag3 = [8.0d0, 8.0d0, 8.0d0]
    rhs3  = [0.0d0, 0.0d0, 0.0d0]
    call condense_pipe_tridiag(3, diag3, offc4, rhs3, 4.0d0, 4.0d0, xr3, xu3, xv3)
    c_eff = 4.0d0 * (1.0d0 - xu3(1))
    call assert_close('condense_pipe_tridiag 4-seg series C_eff = 1.0', c_eff, 1.0d0, 1.0d-12, n_pass, n_fail)
    call assert_close('condense_pipe_tridiag symmetric coupling c*xv(1) = 1.0', 4.0d0 * xv3(1), 1.0d0, 1.0d-12, n_pass, n_fail)
    call assert_close('condense_pipe_tridiag partition of unity xu(2)+xv(2) = 1', xu3(2) + xv3(2), 1.0d0, 1.0d-12, n_pass, n_fail)

    ! Tridiagonal condensation with storage + nonzero RHS: exact linear residual check
    diag3 = [10.0d0, 12.0d0, 11.0d0]
    offc4 = [3.0d0, 4.0d0, 5.0d0, 2.0d0]
    rhs3  = [7.0d0, -3.0d0, 9.0d0]
    call condense_pipe_tridiag(3, diag3, offc4, rhs3, offc4(1), offc4(4), xr3, xu3, xv3)
    res_m = abs(diag3(1)*xr3(1) - offc4(2)*xr3(2) - rhs3(1)) + &
            abs(-offc4(2)*xr3(1) + diag3(2)*xr3(2) - offc4(3)*xr3(3) - rhs3(2)) + &
            abs(-offc4(3)*xr3(2) + diag3(3)*xr3(3) - rhs3(3))
    call assert_close('condense_pipe_tridiag exact T*xr = rhs residual', res_m, 0.0d0, 1.0d-12, n_pass, n_fail)

    ! Side (curb) inlet weir vs orifice capture + surcharge guard
    call clear_pipe_2d_coupling()
    p2d_active = .true.; p2d_n_nodes = 1; p2d_n_conn = 1
    allocate(p2d_conn_node(1), p2d_conn_area(1), p2d_conn_cell(1))
    allocate(p2d_has_top(1), p2d_top_surch(1), p2d_has_side(1), p2d_side_surch(1))
    allocate(p2d_top_el(1), p2d_top_oa(1), p2d_top_ocd(1), p2d_top_wl(1), p2d_top_wcd(1))
    allocate(p2d_side_el(1), p2d_side_rise(1), p2d_side_span(1), p2d_side_ocd(1), p2d_side_wcd(1))
    p2d_conn_node(1) = 1; p2d_conn_area(1) = 1; p2d_conn_cell(1) = 1
    p2d_has_top(1) = .false.; p2d_top_surch(1) = .false.
    p2d_has_side(1) = .true.; p2d_side_surch(1) = .false.
    p2d_side_el(1) = 20.0d0; p2d_side_rise(1) = 0.5d0; p2d_side_span(1) = 4.0d0
    p2d_side_ocd(1) = 0.67d0; p2d_side_wcd(1) = 3.0d0

    ! Shallow curb depth h = 0.25 ft -> weir control: 3.0 * 4.0 * 0.25^1.5 = 1.50 cfs
    call eval_pipe_inlet_capture(1, 20.25d0, g, q_side, dq_side)
    exp_qs = 3.0d0 * 4.0d0 * (0.25d0 ** 1.5d0)
    call assert_close('side curb inlet weir regime Q = 1.50', q_side, exp_qs, 1.0d-9, n_pass, n_fail)
    ! Deep curb ponding h = 2.0 ft -> orifice control: 0.67 * (0.5*4.0) * sqrt(2*g*(2.0 - 0.25))
    call eval_pipe_inlet_capture(1, 22.0d0, g, q_side, dq_side)
    exp_qs = 0.67d0 * (0.5d0 * 4.0d0) * sqrt(2.0d0 * g * (2.0d0 - 0.25d0))
    call assert_close('side curb inlet orifice regime Q', q_side, exp_qs, 1.0d-9, n_pass, n_fail)
    call clear_pipe_2d_coupling()
  end subroutine test_pipe_segment_and_condensation

  ! ==========================================================================
  ! Group 10: Wave-3 Physics Fixes (Barkau SLGV Storage, 2D Closed-Wall Grad,
  !           Pump Startup/Shutdown Ramp & 2D Outlet-Cell Tailwater Storage)
  ! ==========================================================================
  subroutine test_wave3_physics_fixes(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    type(xs_geom_t) :: xs
    real(real64) :: xval(23, 3), al, ac, ar, kl, kc, kr
    integer(c_int32_t) :: fc3(2, 2)
    logical :: is_int3(2)
    real(real64) :: xy3(2, 3), crest3(2), bed3(3), z3(3), ginvm3(3, 3), grhs3(2, 3), gz3(2, 3)
    real(real64) :: f0, f1, f2, f3, f_inst, f_sd
    real(real64) :: ve_z(3), ve_v(3), fa_z(3), fa_a(3), fa_wp(3), fa_n(3), vol_o, z_o, z_eq1, z_eq2
    integer :: step_k

    write(*, '(A)') '[Group 10] Wave-3 Physics Fixes (Barkau Storage/SLGV, Neumann Grad, Pump Ramp & Outlet Cell)'

    ! 1. 1D interp_htab_parts uses total storage area max(cols 2..4, cols 5..7)
    xs%i_start = 1; xs%n_pts = 3; xs%len_lob = 800.0d0; xs%len_ch = 1200.0d0; xs%len_rob = 1400.0d0
    xs%len_ob = 0.5d0 * (xs%len_lob + xs%len_rob)
    xval = 0.0d0
    xval(1, :) = [100.0d0, 105.0d0, 110.0d0]
    ! Active flow areas (cols 2..4)
    xval(2, :) = [  0.0d0, 100.0d0, 400.0d0]
    xval(3, :) = [  0.0d0, 300.0d0, 700.0d0]
    xval(4, :) = [  0.0d0, 120.0d0, 500.0d0]
    ! Total storage areas including ineffective/levee zones (cols 5..7)
    xval(5, :) = [  0.0d0, 250.0d0, 900.0d0]
    xval(6, :) = [  0.0d0, 300.0d0, 700.0d0]
    xval(7, :) = [  0.0d0, 220.0d0, 800.0d0]
    xval(8, :) = [  0.0d0, 1.0d4, 5.0d4]
    xval(9, :) = [  0.0d0, 4.0d4, 1.2d5]
    xval(10, :) = [ 0.0d0, 1.5d4, 6.0d4]
    xval(17, :) = [ 10.0d0, 100.0d0, 200.0d0]
    call interp_htab_parts(xs, xval, 107.5d0, al, ac, ar, kl, kc, kr)
    call assert_close('interp_htab_parts LOB storage area (col 5)', al, 575.0d0, 1.0d-9, n_pass, n_fail)
    call assert_close('interp_htab_parts CH storage area (col 6)',  ac, 500.0d0, 1.0d-9, n_pass, n_fail)
    call assert_close('interp_htab_parts ROB storage area (col 7)', ar, 510.0d0, 1.0d-9, n_pass, n_fail)
    call assert_close('Barkau SLGV overbank reach length = 0.5*(LOB+ROB)', xs%len_ob, 1100.0d0, 1.0d-12, n_pass, n_fail)

    ! Fallback when cols 5..7 are zero (synthetic minimal HTAB) -> uses cols 2..4
    xval(5:7, :) = 0.0d0
    call interp_htab_parts(xs, xval, 107.5d0, al, ac, ar, kl, kc, kr)
    call assert_close('interp_htab_parts fallback LOB flow area (col 2)', al, 250.0d0, 1.0d-9, n_pass, n_fail)
    call assert_close('interp_htab_parts fallback ROB flow area (col 4)', ar, 310.0d0, 1.0d-9, n_pass, n_fail)

    ! 2. Closed-wall Neumann BC (dz/dn = 0) in compute_2d_grad_z normal matrix:
    ! Cell 1 at (0,0) has internal neighbors Cell 2 at (0,+10) and Cell 3 at (0,-10) with dZ/dy = 0.02,
    ! plus a closed wall in +x direction (dxc=10, dyc=0, dh=0) included in grad_invm -> exact (0, 0.02).
    xy3(:, 1) = [0.0d0,   0.0d0]
    xy3(:, 2) = [0.0d0,  10.0d0]
    xy3(:, 3) = [0.0d0, -10.0d0]
    fc3(:, 1) = [0_c_int32_t, 1_c_int32_t]
    fc3(:, 2) = [0_c_int32_t, 2_c_int32_t]
    is_int3 = .true.; crest3 = 0.0d0; bed3 = 0.0d0
    z3 = [10.0d0, 10.2d0, 9.8d0]
    ginvm3 = 0.0d0
    ! Unit normals give one x constraint and two y constraints.
    ginvm3(:, 1) = [1.0d0, 0.0d0, 0.5d0]
    call compute_2d_grad_z(3, 3, 2, fc3, is_int3, xy3, crest3, bed3, z3, ginvm3, grhs3, gz3)
    call assert_close('closed-wall Neumann grad_z normal component = 0', gz3(1, 1), 0.0d0, 1.0d-12, n_pass, n_fail)
    call assert_close('closed-wall Neumann grad_z tangential component = 0.02', gz3(2, 1), 0.02d0, 1.0d-12, n_pass, n_fail)
    crest3 = [10.05d0, 10.0d0]
    ginvm3(3, 2) = 1.0d0
    call compute_2d_grad_z(3, 3, 2, fc3, is_int3, xy3, crest3, bed3, z3, ginvm3, grhs3, gz3)
    call assert_close('overtopped face contributes on low side, closed face excluded', gz3(2, 1), 0.01d0, 1.0d-12, n_pass, n_fail)
    call assert_close('overtopped face contributes on high side', gz3(2, 2), 0.02d0, 1.0d-12, n_pass, n_fail)
    bed3(1) = z3(1)
    call compute_2d_grad_z(3, 3, 2, fc3, is_int3, xy3, crest3, bed3, z3, ginvm3, grhs3, gz3)
    call assert_close('dry receiving cell has no surface gradient', gz3(2, 1), 0.0d0, 1.0d-12, n_pass, n_fail)
    bed3(1) = 0.0d0
    crest3(1) = 10.15d0
    call compute_2d_grad_z(3, 3, 2, fc3, is_int3, xy3, crest3, bed3, z3, ginvm3, grhs3, gz3)
    call assert_close('free overfall weights receiving side by head/drop', gz3(2, 1), 0.01d0/3.d0, 1.0d-12, n_pass, n_fail)
    call assert_close('free overfall retains upstream slope', gz3(2, 2), 0.02d0, 1.0d-12, n_pass, n_fail)

    ! 3. Pump startup / shutdown linear ramp (pump_ramp_step)
    f0 = pump_ramp_step(.true.,  0.0d0, 60.0d0, 300.0d0, 0.0d0)
    f1 = pump_ramp_step(.true.,  f0,    96.0d0, 300.0d0, 0.0d0)
    f2 = pump_ramp_step(.true.,  0.9d0, 60.0d0, 300.0d0, 0.0d0)
    f3 = pump_ramp_step(.false., 1.0d0, 60.0d0, 300.0d0, 0.0d0)
    f_sd = pump_ramp_step(.false., 1.0d0, 60.0d0, 300.0d0, 120.0d0)
    f_inst = pump_ramp_step(.true., 0.0d0, 60.0d0, 0.0d0, 0.0d0)
    call assert_close('pump_ramp_step startup 60s/300s = 0.20', f0, 0.20d0, 1.0d-12, n_pass, n_fail)
    call assert_close('pump_ramp_step startup 156s/300s = 0.52', f1, 0.52d0, 1.0d-12, n_pass, n_fail)
    call assert_close('pump_ramp_step startup clamps at 1.0', f2, 1.0d0, 1.0d-12, n_pass, n_fail)
    call assert_close('pump_ramp_step instant shutdown = 0.0', f3, 0.0d0, 1.0d-12, n_pass, n_fail)
    call assert_close('pump_ramp_step gradual shutdown 60s/120s = 0.50', f_sd, 0.50d0, 1.0d-12, n_pass, n_fail)
    call assert_close('pump_ramp_step zero startup time -> 1.0', f_inst, 1.0d0, 1.0d-12, n_pass, n_fail)

    ! 4. 1-cell 2D outlet-cell tailwater storage + internal face Manning drainage
    ve_z = [40.0d0, 41.0d0, 42.0d0]
    ve_v = [0.0d0, 2000.0d0, 6000.0d0]
    fa_z = [41.0d0, 41.5d0, 42.0d0]
    fa_a = [0.0d0, 15.0d0, 40.0d0]
    fa_wp = [0.0d0, 30.0d0, 50.0d0]
    fa_n = [0.06d0, 0.06d0, 0.06d0]
    vol_o = 0.0d0; z_o = 40.0d0
    ! Below crest (z < 41.0): zero drainage -> exact volume accumulation 20 cfs * 50s = 1000 ft^3 -> z = 40.5
    call step_pump_outlet_cell(3, ve_z, ve_v, 4000.0d0, 3, fa_z, fa_a, fa_wp, fa_n, 200.0d0, &
                               1.4859d0, 20.0d0, 50.0d0, vol_o, z_o)
    call assert_close('outlet cell below crest pure storage vol = 1000', vol_o, 1000.0d0, 1.0d-9, n_pass, n_fail)
    call assert_close('outlet cell below crest exact V-E z = 40.5', z_o, 40.5d0, 1.0d-9, n_pass, n_fail)
    ! Pump continuously above crest -> drains across face and reaches bounded steady equilibrium above crest
    do step_k = 1, 200
      call step_pump_outlet_cell(3, ve_z, ve_v, 4000.0d0, 3, fa_z, fa_a, fa_wp, fa_n, 200.0d0, &
                                 1.4859d0, 20.0d0, 10.0d0, vol_o, z_o)
    end do
    z_eq1 = z_o
    call step_pump_outlet_cell(3, ve_z, ve_v, 4000.0d0, 3, fa_z, fa_a, fa_wp, fa_n, 200.0d0, &
                               1.4859d0, 20.0d0, 10.0d0, vol_o, z_o)
    z_eq2 = z_o
    call assert_true('outlet cell above crest stabilizes above fmin', z_eq1 > 41.0d0 .and. z_eq1 < 43.0d0, n_pass, n_fail)
    call assert_close('outlet cell reaches steady balance dz < 1e-3', z_eq2, z_eq1, 1.0d-3, n_pass, n_fail)
  end subroutine test_wave3_physics_fixes

  ! ==========================================================================
  ! Group 11: U1 Navigation Dam Pool Control (solve_navdam_opening)
  ! ==========================================================================
  subroutine test_overflow_motion(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    type(nav_dam_t) :: dam
    type(overflow_motion_t) :: motion
    type(gate_grp_t) :: gates(2)

    dam%has_hp_cp = .true.; dam%hinge_xs = 3
    dam%open_rate = 0.6d0; dam%close_rate = 0.4d0
    dam%min_open = 0.5d0; dam%max_open = 5.0d0
    gates%method = 3; gates%str_idx = 2; gates%height = 8.0d0
    call assert_close('parallel groups keep pool initialization', overflow_limit(gates,2,dam),0.d0,1.d-12,n_pass,n_fail)
    gates(2)%str_idx = 4
    gates(1)%method = 1
    call assert_close('sluice keeps pool initialization', overflow_limit(gates,2,dam),0.d0,1.d-12,n_pass,n_fail)
    gates(1)%method = 3
    motion%limit = overflow_limit(gates,2,dam)
    call assert_close('opening respects lower of height and setting',motion%limit,5.d0,1.d-12,n_pass,n_fail)
    dam%cur_open = motion%limit
    motion%requested = 2.0d0; motion%discharge = 80.0d0
    call advance_overflow(dam,motion,30.d0,80.d0,.false.)
    call assert_close('first motion uses actual dt',dam%cur_open,4.8d0,1.d-12,n_pass,n_fail)
    call advance_overflow(dam,motion,60.d0,200.d0,.true.)
    call assert_close('travel continues between decisions',dam%cur_open,4.4d0,1.d-12,n_pass,n_fail)
    call advance_overflow(dam,motion,60.d0,79.d0,.true.)
    call advance_overflow(dam,motion,60.d0,110.d0,.true.)
    call assert_close('hold after crossing target',dam%cur_open,4.4d0,1.d-12,n_pass,n_fail)
    motion%requested = 9.0d0; motion%discharge = 120.0d0
    call advance_overflow(dam,motion,15.d0,90.d0,.false.)
    call assert_close('independent opening speed',dam%cur_open,4.55d0,1.d-12,n_pass,n_fail)
    call advance_overflow(dam,motion,60.d0,100.d0,.true.)
    call assert_close('no overshoot at upper stop',dam%cur_open,5.d0,1.d-12,n_pass,n_fail)
    motion%requested = 0.d0
    call advance_overflow(dam,motion,900.d0,200.d0,.false.)
    call assert_close('respect minimum setting',dam%cur_open,0.5d0,1.d-12,n_pass,n_fail)
  end subroutine test_overflow_motion

  subroutine test_u1_navdam_pool_control(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    type(struct_conn_t) :: st
    type(xs_geom_t) :: xs_u, xs_d
    type(gate_grp_t) :: ggs(1)
    type(culv_grp_t) :: cgs(1)
    type(hydro_bc_t) :: bcs(MAX_BC)
    real(real64) :: xval(23, 3), psta(2), pel(2)
    real(real64) :: b_eq, b_lo, b_hi, b_cap, q_chk, b_sub, q_sub
    real(real64), parameter :: g_us = 32.174d0, phi_us = 1.4859d0

    write(*, '(A)') '[Group 11] U1 Navigation Dam Pool Control (solve_navdam_opening)'
    st%kind = 1; st%has_pt = .false.; st%prof_cnt = 0; st%is_ogee = .false.
    st%weir_elev = 105.0d0; st%weir_len = 200.0d0; st%weir_coef = 3.0d0
    st%culv_nbar = 0; st%br_area = 0.0d0
    xs_u%i_start = 1; xs_u%n_pts = 3; xs_u%z_min = 70.0d0; xs_u%z_max = 110.0d0; xs_u%len_ch = 500.0d0
    xs_d = xs_u
    xval = 0.0d0
    xval(1, :) = [70.0d0, 90.0d0, 110.0d0]
    xval(3, :) = [0.0d0, 4000.0d0, 8000.0d0]
    xval(9, :) = [0.0d0, 5.0d5, 2.0d6]
    xval(17, :) = [200.0d0, 200.0d0, 200.0d0]
    psta = [0.0d0, 200.0d0]; pel = [105.0d0, 105.0d0]

    ggs(1)%str_idx = 1; ggs(1)%name = 'Gate #1'; ggs(1)%openings = 4
    ggs(1)%height = 15.0d0; ggs(1)%width = 25.0d0; ggs(1)%invert = 75.0d0
    ggs(1)%method = 1; ggs(1)%sluice_cd = 0.6d0; ggs(1)%radial_cd = 0.6d0
    ggs(1)%orif_cd = 0.8d0; ggs(1)%weir_cd = 3.0d0
    ggs(1)%open_exp = 1.0d0; ggs(1)%head_exp = 0.5d0
    ggs(1)%use_ctrl_open = .true.; ggs(1)%ctrl_open = 0.0d0; ggs(1)%bc_idx = 0

    ! 1. Exact equilibrium pool control (z_pool=94.5, z_ds=80.0, Q_in=10000 cfs)
    b_eq = solve_navdam_opening(st, 1, 94.5d0, 80.0d0, 10000.0d0, xs_u, xs_d, xval, &
                                psta, pel, ggs, 1, cgs, 0, bcs, 0.0d0, g_us, phi_us, 0.0d0)
    ggs(1)%ctrl_open = b_eq
    q_chk = inline_struct_q(st, 94.5d0, 80.0d0, xs_u, xs_d, xval, psta, pel, ggs, 1, cgs, 0, 1, bcs, 0.0d0, g_us, phi_us)
    call assert_true('navdam partial opening strictly inside (0, height)', b_eq > 0.1d0 .and. b_eq < 14.9d0, n_pass, n_fail)
    call assert_close('navdam equilibrium gate discharge matches Q_target', q_chk, 10000.0d0, 1.0d-2, n_pass, n_fail)

    ! 2. Zero inflow -> gate closes completely
    b_lo = solve_navdam_opening(st, 1, 94.5d0, 80.0d0, 0.0d0, xs_u, xs_d, xval, &
                                psta, pel, ggs, 1, cgs, 0, bcs, 0.0d0, g_us, phi_us, 0.0d0)
    call assert_close('navdam zero-flow closes gate to 0', b_lo, 0.0d0, 1.0d-12, n_pass, n_fail)

    ! 3. Extreme flood inflow -> gate saturates cleanly at max height (15 ft)
    b_hi = solve_navdam_opening(st, 1, 94.5d0, 80.0d0, 5.0d5, xs_u, xs_d, xval, &
                                psta, pel, ggs, 1, cgs, 0, bcs, 0.0d0, g_us, phi_us, 0.0d0)
    call assert_close('navdam flood inflow saturates at max height', b_hi, 15.0d0, 1.0d-12, n_pass, n_fail)

    ! 4. Max-open cap enforcement (h_cap = 8.0 < height = 15.0)
    b_cap = solve_navdam_opening(st, 1, 94.5d0, 80.0d0, 5.0d5, xs_u, xs_d, xval, &
                                 psta, pel, ggs, 1, cgs, 0, bcs, 0.0d0, g_us, phi_us, 8.0d0)
    call assert_close('navdam h_cap clamps maximum opening to 8.0 ft', b_cap, 8.0d0, 1.0d-12, n_pass, n_fail)

    ! 5. Submerged tailwater requires wider opening than free tailwater for same Q
    b_sub = solve_navdam_opening(st, 1, 94.5d0, 92.5d0, 10000.0d0, xs_u, xs_d, xval, &
                                 psta, pel, ggs, 1, cgs, 0, bcs, 0.0d0, g_us, phi_us, 0.0d0)
    ggs(1)%ctrl_open = b_sub
    q_sub = inline_struct_q(st, 94.5d0, 92.5d0, xs_u, xs_d, xval, psta, pel, ggs, 1, cgs, 0, 1, bcs, 0.0d0, g_us, phi_us)
    call assert_true('navdam submerged TW requires wider opening', b_sub > b_eq, n_pass, n_fail)
    call assert_close('navdam submerged equilibrium Q matches target', q_sub, 10000.0d0, 1.0d-2, n_pass, n_fail)
  end subroutine test_u1_navdam_pool_control

  ! ==========================================================================
  ! Group 12: U2 Rule-Controlled Gates & 1D Pump Stations
  ! ==========================================================================
  subroutine test_u2_rule_gates_and_pumps(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    type(rule_set_t) :: rsets(2)
    type(rule_gate_t) :: rgates(1)
    type(pump_sta_1d_t) :: pumps(1)
    type(gate_grp_t) :: ggs(1)
    real(real64) :: z_xs(2), q_xs(2), q_p0, q_p1, q_p2, q_p_hi
    real(real64), parameter :: jdn0 = 2458849.5d0  ! 2020-01-01 00:00:00 (JDN midnight)

    write(*, '(A)') '[Group 12] U2 Rule-Controlled Gates & 1D Pump Stations'

    ! Build 1D Pump Station with 2 pumps and 3-point HQ curve: H=[0, 10, 25], Q=[200, 120, 0]
    pumps(1)%name = 'PumpSta1'; pumps(1)%xs_from = 1; pumps(1)%xs_to = 2
    pumps(1)%n_pumps = 2
    pumps(1)%pump_names(1) = 'Pump #1'; pumps(1)%pump_names(2) = 'Pump #2'
    pumps(1)%ws_on(1) = 102.0d0; pumps(1)%ws_off(1) = 99.0d0
    pumps(1)%ws_on(2) = 103.0d0; pumps(1)%ws_off(2) = 100.0d0
    pumps(1)%is_on = .false.; pumps(1)%force_mode = -1
    pumps(1)%n_hq = 3
    pumps(1)%hq_head(1:3) = [0.0d0, 10.0d0, 25.0d0]
    pumps(1)%hq_flow(1:3) = [200.0d0, 120.0d0, 0.0d0]

    ! 1. eval_pump_1d_q tests (all off, 1 on at mid-head, 2 on at low-head, above shutoff)
    q_p0 = eval_pump_1d_q(pumps(1), 100.0d0, 105.0d0)
    call assert_close('pump station Q=0 when all pumps off', q_p0, 0.0d0, 1.0d-12, n_pass, n_fail)
    pumps(1)%is_on(1) = .true.
    q_p1 = eval_pump_1d_q(pumps(1), 100.0d0, 105.0d0)  ! dH=5 -> 160 cfs
    call assert_close('pump station 1 pump HQ interp at dH=5 ft', q_p1, 160.0d0, 1.0d-9, n_pass, n_fail)
    pumps(1)%is_on(2) = .true.
    q_p2 = eval_pump_1d_q(pumps(1), 100.0d0, 100.0d0)  ! dH=0 -> 2*200 = 400 cfs
    call assert_close('pump station 2 pumps at dH=0 ft = 400 cfs', q_p2, 400.0d0, 1.0d-9, n_pass, n_fail)
    q_p_hi = eval_pump_1d_q(pumps(1), 100.0d0, 130.0d0) ! dH=30 >= 25 -> 0 cfs
    call assert_close('pump station above shutoff head = 0 cfs', q_p_hi, 0.0d0, 1.0d-12, n_pass, n_fail)

    ! 2. Rule Set #1 (Gate Time-of-Day rule):
    !    hr = Time(End); IF hr == 5 THEN Set Gate #1 = 4.0 ELSE Set Gate #1 = 0.0 ENDIF
    rgates(1)%gate_name = 'Gate #1'; rgates(1)%gg_idx = 1
    rgates(1)%init_open = 2.0d0; rgates(1)%min_open = 0.0d0; rgates(1)%max_open = 10.0d0
    rgates(1)%open_rate = 1.0d0; rgates(1)%close_rate = 1.0d0  ! ft/min
    ggs(1)%name = 'Gate #1'; ggs(1)%height = 10.0d0

    rsets(1)%target_kind = 1; rsets(1)%n_ops = 6
    ! op 1: Get Time -> hr
    rsets(1)%ops(1)%op_type = 2; rsets(1)%ops(1)%sim_group = 'Time'; rsets(1)%ops(1)%time_mode = 0
    rsets(1)%ops(1)%var_name = 'hr'
    ! op 2: IF hr == 5
    rsets(1)%ops(2)%op_type = 4; rsets(1)%ops(2)%branch_type = 0; rsets(1)%ops(2)%cmp1 = 5
    rsets(1)%ops(2)%n_expr = 2
    rsets(1)%ops(2)%expr_var(1) = 'hr'; rsets(1)%ops(2)%expr_coef(1) = 1.0d0; rsets(1)%ops(2)%expr_const(1) = 0.0d0
    rsets(1)%ops(2)%expr_var(2) = ' ';  rsets(1)%ops(2)%expr_coef(2) = 0.0d0; rsets(1)%ops(2)%expr_const(2) = 5.0d0
    ! op 3: Set Gate #1 = 4.0
    rsets(1)%ops(3)%op_type = 3; rsets(1)%ops(3)%sim_group = 'Inline Structures'
    rsets(1)%ops(3)%gate_name = 'Gate #1'; rsets(1)%ops(3)%n_expr = 1
    rsets(1)%ops(3)%expr_var(1) = ' '; rsets(1)%ops(3)%expr_const(1) = 4.0d0
    ! op 4: ELSE
    rsets(1)%ops(4)%op_type = 4; rsets(1)%ops(4)%branch_type = 4
    ! op 5: Set Gate #1 = 0.0
    rsets(1)%ops(5)%op_type = 3; rsets(1)%ops(5)%sim_group = 'Inline Structures'
    rsets(1)%ops(5)%gate_name = 'Gate #1'; rsets(1)%ops(5)%n_expr = 1
    rsets(1)%ops(5)%expr_var(1) = ' '; rsets(1)%ops(5)%expr_const(1) = 0.0d0
    ! op 6: ENDIF
    rsets(1)%ops(6)%op_type = 4; rsets(1)%ops(6)%branch_type = 5

    ! Rule Set #2 (Pump rule): IF Gate #1 cur_open < 0.5 THEN Turn Pump #1 On ENDIF
    rsets(2)%target_kind = 2; rsets(2)%pump_idx = 1; rsets(2)%n_ops = 4
    rsets(2)%ops(1)%op_type = 2; rsets(2)%ops(1)%sim_group = 'Inline Structures'
    rsets(2)%ops(1)%sim_func = 'Gate Opening'; rsets(2)%ops(1)%gate_name = 'Gate #1'; rsets(2)%ops(1)%var_name = 'go'
    rsets(2)%ops(2)%op_type = 4; rsets(2)%ops(2)%branch_type = 0; rsets(2)%ops(2)%cmp1 = 1
    rsets(2)%ops(2)%n_expr = 2
    rsets(2)%ops(2)%expr_var(1) = 'go'; rsets(2)%ops(2)%expr_coef(1) = 1.0d0; rsets(2)%ops(2)%expr_const(1) = 0.0d0
    rsets(2)%ops(2)%expr_var(2) = ' ';  rsets(2)%ops(2)%expr_coef(2) = 0.0d0; rsets(2)%ops(2)%expr_const(2) = 0.5d0
    rsets(2)%ops(3)%op_type = 3; rsets(2)%ops(3)%sim_group = 'Pump Stations'
    rsets(2)%ops(3)%sim_func = 'Turn Pump On'; rsets(2)%ops(3)%pump_name = 'Pump #1'
    rsets(2)%ops(4)%op_type = 4; rsets(2)%ops(4)%branch_type = 5

    z_xs = [100.5d0, 105.0d0]; q_xs = [500.0d0, 500.0d0]
    call eval_rules_and_pumps_1d(2, rsets, 1, rgates, 1, pumps, 2, z_xs, q_xs, ggs, 1, jdn0, 0.0d0, 60.0d0, .true.)
    call assert_close('rule init sets gate opening to init_open=2.0', rgates(1)%cur_open, 2.0d0, 1.0d-12, n_pass, n_fail)

    ! Step at t = 5h (18000s), dt = 60s -> target = 4.0, open_rate=1 ft/min -> cur_open = 3.0
    call eval_rules_and_pumps_1d(2, rsets, 1, rgates, 1, pumps, 2, z_xs, q_xs, ggs, 1, jdn0, 18000.0d0, 60.0d0, .false.)
    call assert_close('ToD rule hour=5 rate-limits gate open 2->3 ft in 1 min', rgates(1)%cur_open, 3.0d0, 1.0d-12, n_pass, n_fail)
    call assert_true('pump #1 stays off while gate open=3.0 >= 0.5', .not. pumps(1)%is_on(1), n_pass, n_fail)

    ! Step at t = 7h (25200s), dt = 600s -> target = 0.0, close_rate closes to 0.0 -> next eval triggers Pump #1 On
    call eval_rules_and_pumps_1d(2, rsets, 1, rgates, 1, pumps, 2, z_xs, q_xs, ggs, 1, jdn0, 25200.0d0, 600.0d0, .false.)
    call assert_close('ToD rule hour=7 closes gate to 0.0 ft', rgates(1)%cur_open, 0.0d0, 1.0d-12, n_pass, n_fail)
    ! Trigger Pump #2 via WSEL On (z_xs(1) = 103.5 > ws_on=103.0) and Pump #1 via gate rule
    z_xs(1) = 103.5d0
    call eval_rules_and_pumps_1d(2, rsets, 1, rgates, 1, pumps, 2, z_xs, q_xs, ggs, 1, jdn0, 25800.0d0, 600.0d0, .false.)
    call assert_true('pump #1 turned on by gate-closed rule', pumps(1)%is_on(1), n_pass, n_fail)
    call assert_true('pump #2 turned on by WSEL > ws_on=103.0', pumps(1)%is_on(2), n_pass, n_fail)

    ! Read concentration from the specified section, not its stage or a
    ! neighboring concentration. Apply the same travel limits as a time rule.
    rsets(1)%ops(1)%sim_group = 'Cross Sections'
    rsets(1)%ops(1)%sim_func = 'Sediment Concentration'
    rsets(1)%ops(1)%ref_xs = 2
    rsets(1)%ops(1)%var_name = 'load'
    rsets(1)%ops(2)%expr_var(1) = 'load'
    rsets(1)%ops(2)%expr_const(2) = 8000.0d0
    rsets(1)%ops(2)%cmp1 = 3
    rsets(1)%ops(3)%sim_group = 'Lateral Structures'
    rsets(1)%ops(5)%sim_group = 'Lateral Structures'
    call eval_rules_and_pumps_1d(1, rsets, 1, rgates, 0, pumps, 2, z_xs, q_xs, ggs, 1, &
        jdn0, 30.0d0, 30.0d0, .false., [9200.0d0, 8000.0d0])
    call assert_close('gate stays closed at threshold', ggs(1)%ctrl_open, 0.0d0, 1.0d-12, n_pass, n_fail)
    call eval_rules_and_pumps_1d(1, rsets, 1, rgates, 0, pumps, 2, z_xs, q_xs, ggs, 1, &
        jdn0, 60.0d0, 30.0d0, .false., [0.0d0, 8001.0d0])
    call assert_close('sediment gate opens at limited rate', ggs(1)%ctrl_open, 0.5d0, 1.0d-12, n_pass, n_fail)
    call eval_rules_and_pumps_1d(1, rsets, 1, rgates, 0, pumps, 2, z_xs, q_xs, ggs, 1, &
        jdn0, 90.0d0, 30.0d0, .false., [9000.0d0, 7999.0d0])
    call assert_close('sediment gate closes below threshold', ggs(1)%ctrl_open, 0.0d0, 1.0d-12, n_pass, n_fail)
  end subroutine test_u2_rule_gates_and_pumps

  ! ==========================================================================
  ! Group 13: U3 Negative-Datum Cross Sections, Normal Depth & Multi-Gate Match
  ! ==========================================================================
  subroutine test_u3_neg_datum_and_multigate(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    real(real64) :: sta(4), elev(4), ms(1), mn(1)
    real(real64) :: al, ac, ar, kl, kc, kr, tw, bt, a_exp, k_exp, p_exp, r_exp
    type(xs_geom_t) :: xs_neg
    real(real64) :: xval(23, 21), z_k, z_norm, a_n, k_n, tw_n, ac_n, bt_n, q_n
    type(gate_grp_t) :: gg_neg
    real(real64) :: q_gate_neg
    integer :: k

    write(*, '(A)') '[Group 13] U3 Negative-Datum Hydraulics & Multi-Gate Name Matching'
    ! Rectangular channel at negative datum: bed = -52.0 ft, banks = -12.0 ft, width = 100 ft, n = 0.03
    sta  = [0.0d0, 0.001d0, 100.001d0, 100.002d0]
    elev = [-12.0d0, -52.0d0, -52.0d0, -12.0d0]
    ms   = [0.0d0]; mn = [0.03d0]

    ! 1. Exact SE integration at z = -32.0 ft (depth = 20 ft, A = 2000 ft^2, P = 140 ft)
    call compute_xs_props_from_se(4, sta, elev, 1, ms, mn, 0.0d0, 100.002d0, 1.4859d0, -32.0d0, &
                                  al, ac, ar, kl, kc, kr, tw, bt)
    a_exp = 2000.0d0; p_exp = 140.0d0; r_exp = a_exp / p_exp
    k_exp = (1.4859d0 / 0.03d0) * a_exp * (r_exp ** (2.0d0 / 3.0d0))
    call assert_close('neg-datum SE area at z=-32 ft = 2000', ac, a_exp, 0.5d0, n_pass, n_fail)
    call assert_close('neg-datum SE top width at z=-32 ft = 100', tw, 100.0d0, 0.05d0, n_pass, n_fail)
    call assert_close('neg-datum SE conveyance K matches Manning', kc, k_exp, 0.005d0 * k_exp, n_pass, n_fail)
    call compute_xs_props_from_se(4, [0.0d0, 0.0d0, 100.0d0, 100.0d0], elev, 1, ms, mn, &
                                  0.0d0, 100.0d0, 1.4859d0, -32.0d0, al, ac, ar, kl, kc, kr, tw, bt)
    call assert_close('Vertical banks contribute both wetted sides', kc, k_exp, 1.0d-8, n_pass, n_fail)

    ! 2. Build 21-point negative-datum HTAB (-52..-12 ft) and solve find_normal_wse -> negative WSE!
    xs_neg%i_start = 1; xs_neg%n_pts = 21; xs_neg%z_min = -52.0d0; xs_neg%z_max = -12.0d0
    xval = 0.0d0
    do k = 1, 21
      z_k = -52.0d0 + 2.0d0 * dble(k - 1)
      call compute_xs_props_from_se(4, sta, elev, 1, ms, mn, 0.0d0, 100.002d0, 1.4859d0, z_k, &
                                    al, ac, ar, kl, kc, kr, tw, bt)
      xval(1, k) = z_k; xval(3, k) = ac; xval(6, k) = ac; xval(9, k) = kc; xval(17, k) = tw; xval(23, k) = bt
    end do
    z_norm = find_normal_wse(xs_neg, xval, 5000.0d0, 1.0d-4)
    call interp_htab(xs_neg, xval, z_norm, a_n, k_n, tw_n, ac_n, bt_n)
    q_n = k_n * sqrt(1.0d-4)
    call assert_true('neg-datum find_normal_wse returns negative WSE in (-52, -12)', &
                     z_norm > -52.0d0 .and. z_norm < -12.0d0, n_pass, n_fail)
    call assert_close('neg-datum normal WSE yields exact Q=5000 cfs', q_n, 5000.0d0, 5.0d0, n_pass, n_fail)

    ! 3. Negative-datum gate flow (sill=-42 ft, z_us=-15 ft, z_ds=-20 ft)
    gg_neg%openings = 3; gg_neg%height = 12.0d0; gg_neg%width = 20.0d0; gg_neg%invert = -42.0d0
    gg_neg%method = 1; gg_neg%sluice_cd = 0.6d0; gg_neg%orif_cd = 0.8d0; gg_neg%weir_cd = 3.0d0
    gg_neg%open_exp = 1.0d0; gg_neg%head_exp = 0.5d0
    q_gate_neg = gate_flow_sub(-15.0d0, -20.0d0, gg_neg, 6.0d0, 32.174d0)
    call assert_true('neg-datum multi-gate submerged flow is positive and finite', q_gate_neg > 1000.0d0, n_pass, n_fail)

    ! 4. Case-insensitive gate name match (str_ieq)
    call assert_true('str_ieq matches Gate #1 vs GATE #1 ignoring case/padding', &
                     str_ieq('Gate #1   ', '  GATE #1'), n_pass, n_fail)
    call assert_true('str_ieq rejects distinct gate names Gate #1 vs Gate #2', &
                     .not. str_ieq('Gate #1', 'Gate #2'), n_pass, n_fail)
  end subroutine test_u3_neg_datum_and_multigate

  ! ==========================================================================
  ! Group 14: U4 Modified Puls Rating-Curve Evaluation
  ! ==========================================================================
  subroutine test_u4_modpuls_routing(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    type(modpuls_rc_t) :: mp
    real(real64) :: z0, zm, zhi, zext, zlow

    write(*, '(A)') '[Group 14] U4 Modified Puls Rating-Curve Evaluation (eval_modpuls_z)'
    mp%n_pts = 4
    allocate(mp%q_pts(4), mp%z_pts(4))
    mp%q_pts = [0.0d0, 1000.0d0, 5000.0d0, 15000.0d0]
    mp%z_pts = [500.0d0, 504.0d0, 512.0d0, 522.0d0]

    z0   = eval_modpuls_z(mp, 0.0d0)
    zm   = eval_modpuls_z(mp, 3000.0d0)
    zhi  = eval_modpuls_z(mp, 15000.0d0)
    zext = eval_modpuls_z(mp, 20000.0d0)
    zlow = eval_modpuls_z(mp, -100.0d0)

    call assert_close('ModPuls RC Q=0 exact lower endpoint z=500', z0, 500.0d0, 1.0d-12, n_pass, n_fail)
    call assert_close('ModPuls RC Q=3000 midpoint linear interp z=508', zm, 508.0d0, 1.0d-12, n_pass, n_fail)
    call assert_close('ModPuls RC Q=15000 exact upper endpoint z=522', zhi, 522.0d0, 1.0d-12, n_pass, n_fail)
    call assert_close('ModPuls RC Q=20000 monotone slope extrapolation z=527', zext, 527.0d0, 1.0d-12, n_pass, n_fail)
    call assert_close('ModPuls RC negative Q clamps at Q=0 z=500', zlow, 500.0d0, 1.0d-12, n_pass, n_fail)
    deallocate(mp%q_pts, mp%z_pts)
  end subroutine test_u4_modpuls_routing

  ! ==========================================================================
  ! Group 15: Pure-Win32 Parallel Pool & Deterministic Active-Set CSR PCG
  ! ==========================================================================
  subroutine test_win32_par_pool_determinism(n_pass, n_fail)
    integer(c_int32_t), intent(inout) :: n_pass, n_fail
    integer, parameter :: NX = 64, NY = 64, N = NX * NY  ! 4096 >= 2048 parallel threshold
    integer(c_int32_t) :: nt_orig, nt_chk, it1, it4
    real(real64), allocatable :: x_in(:), y1(:), y4(:), a(:), b(:), p(:), v1(:), v4(:)
    real(real64), allocatable :: sol1(:), sol4(:), dinv(:), r(:), z(:), pbuf(:), vbuf(:)
    integer(int32), allocatable :: ia(:), ja(:), diag_pos(:), act_list(:)
    real(real64) :: sum1, sum4, denom1, denom4, res1, res4, max_diff, true_res, b_nrm, acc
    logical :: conv1, conv4
    integer :: i, ix, iy, nnz, k, row

    write(*, '(A)') '[Group 15] Pure-Win32 Parallel Pool & Bit-Deterministic CSR PCG (T=1 vs T=4)'
    nt_orig = win32_par_get_threads()
    call assert_true('win32_par_get_threads returns valid count in [1, 16]', nt_orig >= 1 .and. nt_orig <= 16, n_pass, n_fail)

    call win32_par_set_threads(0_c_int32_t)
    nt_chk = win32_par_get_threads()
    call assert_true('win32_par_set_threads(0) clamps to 1', nt_chk == 1_c_int32_t, n_pass, n_fail)

    call win32_par_set_threads(99_c_int32_t)
    nt_chk = win32_par_get_threads()
    call assert_true('win32_par_set_threads(99) clamps to 16', nt_chk == 16_c_int32_t, n_pass, n_fail)

    ! 1. Parallel ax+b + block reduction on N=4096: T=1 vs T=4 exact 0.0 bit-identical
    allocate(x_in(N), y1(N), y4(N))
    do i = 1, N
      x_in(i) = sin(0.13d0 * dble(i)) + 0.01d0 * dble(mod(i, 97))
    end do
    call win32_par_set_threads(1_c_int32_t)
    call win32_par_test_axpb(int(N, c_int32_t), 2.718281828d0, -0.5772156649d0, x_in, y1, sum1)
    call win32_par_set_threads(4_c_int32_t)
    call win32_par_test_axpb(int(N, c_int32_t), 2.718281828d0, -0.5772156649d0, x_in, y4, sum4)
    call assert_true('win32_par_for ax+b T=1 vs T=4 is 0.0 ULP bit-identical', &
                     maxval(abs(y4 - y1)) == 0.0d0 .and. sum1 == sum4, n_pass, n_fail)

    ! 2. Build 64x64 (N=4096) SPD 5-point 2D Laplacian CSR matrix (diag = 4.2, off-diag = -1.0)
    allocate(ia(N + 1), diag_pos(N), act_list(N))
    nnz = 0
    do iy = 1, NY
      do ix = 1, NX
        row = (iy - 1) * NX + ix
        act_list(row) = row
        ia(row) = nnz + 1
        nnz = nnz + 1  ! diagonal
        if (ix > 1)  nnz = nnz + 1
        if (ix < NX) nnz = nnz + 1
        if (iy > 1)  nnz = nnz + 1
        if (iy < NY) nnz = nnz + 1
      end do
    end do
    ia(N + 1) = nnz + 1
    allocate(ja(nnz), a(nnz), b(N), p(N), v1(N), v4(N))
    allocate(sol1(N), sol4(N), dinv(N), r(N), z(N), pbuf(N), vbuf(N))
    k = 0
    do iy = 1, NY
      do ix = 1, NX
        row = (iy - 1) * NX + ix
        k = k + 1; diag_pos(row) = k; ja(k) = row; a(k) = 4.2d0
        if (ix > 1)  then; k = k + 1; ja(k) = row - 1;  a(k) = -1.0d0; end if
        if (ix < NX) then; k = k + 1; ja(k) = row + 1;  a(k) = -1.0d0; end if
        if (iy > 1)  then; k = k + 1; ja(k) = row - NX; a(k) = -1.0d0; end if
        if (iy < NY) then; k = k + 1; ja(k) = row + NX; a(k) = -1.0d0; end if
        b(row) = 1.0d0 + 0.5d0 * cos(0.07d0 * dble(row))
        p(row) = x_in(row)
      end do
    end do

    ! 3. Direct SpMV + dot determinism (T=1 vs T=4)
    call win32_par_set_threads(1_c_int32_t)
    call win32_par_csr_spmv_dot(int(N, c_int32_t), act_list, ia, ja, a, p, v1, denom1)
    call win32_par_set_threads(4_c_int32_t)
    call win32_par_csr_spmv_dot(int(N, c_int32_t), act_list, ia, ja, a, p, v4, denom4)
    call assert_true('win32_par_csr_spmv_dot v vector T=1 vs T=4 is 0.0 ULP bit-identical', &
                     maxval(abs(v4 - v1)) == 0.0d0, n_pass, n_fail)
    call assert_true('win32_par_csr_spmv_dot denom T=1 vs T=4 is 0.0 ULP bit-identical', &
                     denom1 == denom4, n_pass, n_fail)

    ! 4. Full pcg_active_csr solve on N=4096 (T=1 vs T=4)
    sol1 = 0.0d0; pbuf = 0.0d0
    call win32_par_set_threads(1_c_int32_t)
    call pcg_active_csr(N, N, act_list, ia, ja, diag_pos, a, b, sol1, &
                        1.0d-8, 300, it1, res1, conv1, dinv, r, z, pbuf, vbuf)
    sol4 = 0.0d0; pbuf = 0.0d0
    call win32_par_set_threads(4_c_int32_t)
    call pcg_active_csr(N, N, act_list, ia, ja, diag_pos, a, b, sol4, &
                        1.0d-8, 300, it4, res4, conv4, dinv, r, z, pbuf, vbuf)
    call win32_par_set_threads(nt_orig)

    max_diff = maxval(abs(sol4 - sol1))
    call assert_true('pcg_active_csr N=4096 converges under both T=1 and T=4', conv1 .and. conv4, n_pass, n_fail)
    call assert_true('pcg_active_csr N=4096 T=1 vs T=4 exact bit-identical solution & iters', &
                     max_diff == 0.0d0 .and. it1 == it4 .and. res1 == res4, n_pass, n_fail)

    ! Verify true residual ||A*sol4 - b||_2 / ||b||_2 <= 1e-7
    true_res = 0.0d0; b_nrm = 0.0d0
    do row = 1, N
      acc = 0.0d0
      do k = ia(row), ia(row + 1) - 1
        acc = acc + a(k) * sol4(ja(k))
      end do
      true_res = true_res + (acc - b(row)) ** 2
      b_nrm    = b_nrm + b(row) ** 2
    end do
    call assert_true('pcg_active_csr N=4096 true relative residual <= 1e-7', &
                     sqrt(true_res / b_nrm) <= 1.0d-7, n_pass, n_fail)

    deallocate(x_in, y1, y4, ia, diag_pos, act_list, ja, a, b, p, v1, v4)
    deallocate(sol1, sol4, dinv, r, z, pbuf, vbuf)
  end subroutine test_win32_par_pool_determinism

end program test_common_unsteady_unit
