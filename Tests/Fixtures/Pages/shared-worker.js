onconnect = event => { event.ports[0].onmessage = () => close(); };
