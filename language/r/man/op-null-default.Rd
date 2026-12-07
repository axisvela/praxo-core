\name{op-null-default}
\alias{\%||\%}
\title{
Default value for NULL
}
\description{
Returns \code{left} unless it is \code{NULL}, in which case it returns
\code{right}.
}
\usage{
left \%||\% right
}
\arguments{
  \item{left}{Primary value.}
  \item{right}{Fallback value used when \code{left} is \code{NULL}.}
}
\value{
The first non-\code{NULL} of \code{left} and \code{right}.
}
