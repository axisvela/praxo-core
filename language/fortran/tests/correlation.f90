program correlation_tests
  use correlation_vector_tests, only: run_correlation_vectors
  use correlation_cor_runner, only: run_correlation_cor
  implicit none
  integer :: checks, failures, cor_checks, cor_failures
  call run_correlation_vectors(checks, failures)
  call run_correlation_cor(cor_checks, cor_failures)
  checks = checks + cor_checks
  failures = failures + cor_failures
  write(*, '(a,i0,a,i0)') 'correlation tests: checks=', checks, &
    ' failures=', failures
  if (failures /= 0) error stop 1
  write(*, '(a)') 'fortran correlation tests passed'
end program correlation_tests
