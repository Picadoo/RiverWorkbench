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
  logical :: ex, has_1d, has_2d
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

  has_1d = h5_path_exists(fid, 'Geometry/Cross Sections/Attributes') .and. (.not. params%is_2d_only)
  has_2d = h5_path_exists(fid, 'Geometry/2D Flow Areas/Attributes')

  if (params%lava_active > 0) then
    call un_h5_close(fid)
    error stop "Thermal lava kinetics are unavailable in this build."
  end if
  ! Clear Results/Unsteady once before writing 1D/2D/Pipe results
  rc = h5_delete_lnk(fid, 'Results/Unsteady')

  err1d = 0; err2d = 0; errp = 0
  if (has_1d) then
    call run_unet1d(fid, params, bcs, nbc, gws, ngw, ic_path, bco_path, err1d)
  end if
  if (has_2d .and. err1d == 0) then
    call run_fv2d(fid, params, bcs, nbc, ic_path, bco_path, err2d)
  end if
  if (err1d == 0 .and. err2d == 0) call run_pipe_networks_if_present(fid, params, bcs, nbc, errp)

  call un_h5_close(fid)

  if (err1d /= 0 .or. err2d /= 0 .or. errp /= 0) then
    write(*, '(A)') 'Error executing unsteady flow simulation'
    stop 1
  end if

  write(*, '(A)') 'Finished Unsteady Flow Simulation'
end program ras_unsteady_main
