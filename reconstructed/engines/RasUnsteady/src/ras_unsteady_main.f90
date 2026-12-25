program ras_unsteady_main
  use iso_c_binding
  use unsteady_hdf5_mod
  use bfile_parser
  use unet1d_solver
  use fv2d_subgrid_solver
  use pipes_lava_driver
  implicit none

  character(len=512) :: arg1, arg2
  integer :: nargs, err1d, err2d, errp
  integer(c_int32_t) :: fid, rc
  logical :: ex, has_1d, has_2d, has_pipes, output_ok
  character(len=64) :: startup_mode
  character(len=*), parameter :: series = 'Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/'
  integer(c_int32_t) :: rank, rows, cols
  type(sim_params_t) :: params
  type(hydro_bc_t) :: bcs(MAX_BC)
  type(gw_link_t) :: gws(MAX_GW)
  integer :: nbc, ngw
  character(len=512) :: proj_dir, proj_prefix, b_path, p_path, ic_path, bco_path

  write(*, '(A)') 'RiverWorkbench | Unsteady flow'

  nargs = command_argument_count()
  if (nargs < 1) then
    write(*, '(A)') 'HDF_ERROR trying to open HDF output file:'
    write(*, '(A)') 'io.tmp.hdf'
    stop 1
  end if

  call get_command_argument(1, arg1)
  if (nargs >= 2) then
    call get_command_argument(2, arg2)
  else
    arg2 = 'x01'
  end if

  inquire(file=trim(arg1), exist=ex)
  if (.not. ex) then
    write(*, '(A)') 'HDF_ERROR trying to open HDF output file:'
    write(*, '(A)') trim(arg1)
    stop 1
  end if

  fid = un_h5_open(trim(arg1), int(len_trim(arg1), c_int32_t), 1_c_int32_t)
  if (fid < 0) then
    write(*, '(A)') 'HDF_ERROR trying to open HDF output file:'
    write(*, '(A)') trim(arg1)
    stop 1
  end if

  call un_dss_set_message_level(0_c_int32_t)
  call get_project_prefix(arg1, arg2, proj_dir, proj_prefix, b_path, p_path, ic_path, bco_path)
  call load_unsteady_inputs(fid, arg1, arg2, params, bcs, nbc, gws, ngw)
  if (params%active_breach) then
    call un_h5_close(fid)
    write(*, '(A)') 'Active breach evolution is unsupported. Simulation stopped before replacing existing results.'
    stop 1
  end if

  has_1d = h5_path_exists(fid, 'Geometry/Cross Sections/Attributes') .and. (.not. params%is_2d_only)
  has_2d = h5_path_exists(fid, 'Geometry/2D Flow Areas/Attributes')

  if (params%lava_active > 0) then
    call un_h5_close(fid)
    error stop "Thermal lava kinetics are unavailable in this build."
  end if
  ! A cold start would silently change the prescribed initial state.
  startup_mode = ''
  rc = h5_attr_str(fid, 'Event Conditions/Unsteady/Initial Conditions', 'Startup Mode', startup_mode)
  if (rc == 0 .and. str_ieq(trim(startup_mode), 'Restart File')) then
    call un_h5_close(fid)
    write(*, '(A)') 'This plan requires a restart file. Loading a saved hydraulic state is not supported.'
    stop 1
  end if

  ! Reject unreadable geometry before touching results from a previous run.
  has_pipes = h5_path_exists(fid, 'Geometry/Pipe Networks')
  if (.not. has_2d .and. h5_path_exists(fid, 'Geometry/2D Flow Areas/Names')) then
    call un_h5_close(fid)
    write(*, '(A)') 'Unsupported 2D geometry. Rebuild the mesh with a current geometry preprocessor.'
    stop 1
  end if
  if (.not. (has_1d .or. has_2d .or. has_pipes)) then
    call un_h5_close(fid)
    write(*, '(A)') 'No supported river, mesh or pipe geometry was found. Check the project geometry.'
    stop 1
  end if

  ! Clear Results/Unsteady once before writing 1D/2D/Pipe results
  rc = h5_delete_lnk(fid, 'Results/Unsteady')
  if (h5_path_exists(fid, 'Results/Unsteady')) then
    call un_h5_close(fid)
    write(*, '(A)') 'Could not clear previous simulation results. Check the output file.'
    stop 1
  end if

  err1d = 0; err2d = 0; errp = 0
  if (has_1d) then
    call run_unet1d(fid, params, bcs, nbc, gws, ngw, ic_path, bco_path, err1d)
  end if
  if (has_2d .and. err1d == 0) then
    call run_fv2d(fid, params, bcs, nbc, ic_path, bco_path, err2d)
  end if
  if (err1d == 0 .and. err2d == 0) call run_pipe_networks_if_present(fid, params, bcs, nbc, errp)

  ! A zero return code from a skipped solver is not evidence of output.
  if (err1d == 0 .and. err2d == 0 .and. errp == 0) then
    if (has_1d .or. has_2d) then
      rc = h5_dims(fid, series//'Time', rank, rows, cols)
      output_ok = rc == 0 .and. rank == 1 .and. rows > 0
      if (has_1d) output_ok = output_ok .and. h5_path_exists(fid, series//'Cross Sections/Water Surface')
      if (has_2d) output_ok = output_ok .and. h5_path_exists(fid, series//'2D Flow Areas')
    else
      output_ok = h5_path_exists(fid, series//'Pipe Networks')
    end if
    if (.not. output_ok) then
      call un_h5_close(fid)
      write(*, '(A)') 'No complete hydraulic time series was written. Check the mesh and boundary data.'
      stop 1
    end if
  end if
  call un_h5_close(fid)

  if (err1d /= 0 .or. err2d /= 0 .or. errp /= 0) then
    write(*, '(A)') 'Error executing unsteady flow simulation'
    stop 1
  end if

  write(*, '(A)') 'Finished Unsteady Flow Simulation'
end program ras_unsteady_main
