complete -c ssh-to-age -f
complete -c ssh-to-age -s i -r -F -d 'Input path'
complete -c ssh-to-age -s o -r -F -d 'Output path'
complete -c ssh-to-age -o private-key -d 'Convert a private key instead of a public key'
complete -c ssh-to-age -o stdinpass -d 'Read the private key passphrase from stdin'
complete -c ssh-to-age -o version -d 'Show version and exit'
