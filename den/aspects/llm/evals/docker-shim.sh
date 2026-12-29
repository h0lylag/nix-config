if [[ ${1-} == compose ]]; then
  project=
  for ((i = 2; i <= $#; i++)); do
    case ${!i} in
      --project-name)
        i=$((i + 1))
        project=${!i}
        ;;
      --project-directory | -f) i=$((i + 1)) ;;
      cp)
        operands=("${@:i+1}")
        for n in "${!operands[@]}"; do
          if [[ ${operands[n]} == main:* ]]; then
            container=$(podman ps --quiet \
              --filter "label=com.docker.compose.project=$project" \
              --filter label=com.docker.compose.service=main)
            operands[n]=$container:${operands[n]#main:}
          fi
        done
        exec podman cp "${operands[@]}"
        ;;
      -*) ;;
      *) break ;;
    esac
  done
fi
# Under its own name Core-19 would use its Podman mode, which needs slirp4netns.
exec -a docker podman "$@"
