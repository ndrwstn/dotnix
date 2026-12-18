# Host keys and builder access are provisioned manually on the LXC.
# The machine-local agenix payload is Austin's Linux login password hash.
{ ... }: {
  age.secrets.login-password-austin = {
    file = ../../secrets/login/password-austin.age;
    owner = "root";
    group = "root";
    mode = "0400";
  };
}
